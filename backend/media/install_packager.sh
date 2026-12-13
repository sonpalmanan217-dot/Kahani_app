#!/usr/bin/env bash
# One-command installer for the Kahani video packaging worker (Ubuntu / Debian).
#
#   curl -fsSL https://raw.githubusercontent.com/sonpalmanan217-dot/Kahani_app/main/backend/media/install_packager.sh | sudo bash
#   (or: sudo bash install_packager.sh)
#
# What it does:
#   1. installs ffmpeg, python3 and git
#   2. puts the code in /opt/kahani (git clone, or git pull when it is already there)
#   3. writes /opt/kahani/backend/media/.env — public values are filled in, the three secrets
#      are asked for on the terminal (typed hidden, never shown, never sent anywhere else)
#   4. runs one test pass (processes a queued upload if there is one)
#   5. installs and starts the systemd service "kahani-packager" (restarts on crash and on reboot)
#
# Re-run it any time to update the code; it keeps your .env unless you choose to re-enter it.
# This machine holds the Supabase secret key and R2 keys: do NOT run AI agents on it.
set -euo pipefail

REPO="https://github.com/sonpalmanan217-dot/Kahani_app.git"
DIR="/opt/kahani"
MEDIA="$DIR/backend/media"
ENVF="$MEDIA/.env"
SVC_USER="kahani"

# Public, non-secret values for this project.
SUPABASE_URL="https://tewhdppsxegceqlamoqt.supabase.co"
R2_ACCOUNT_ID="7359cff2f7f97142d619b7e3113fa3f5"
R2_BUCKET="kahani-media"
MEDIA_BASE_URL="https://kahani-media.tracksync.tech"

if [ "$(id -u)" -ne 0 ]; then echo "Please run with sudo."; exit 1; fi
if ! command -v apt-get >/dev/null; then echo "This installer supports Ubuntu/Debian (apt). See worker_package.md for other systems."; exit 1; fi

echo "==> 1/5 Installing ffmpeg, python3, git"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ffmpeg python3 git ca-certificates >/dev/null
python3 - <<'PY'
import sys
assert sys.version_info >= (3, 9), "Python 3.9+ needed"
PY

echo "==> 2/5 Getting the code into $DIR"
if [ -d "$DIR/.git" ]; then git -C "$DIR" pull -q --ff-only; else git clone -q --depth 1 "$REPO" "$DIR"; fi

id -u "$SVC_USER" >/dev/null 2>&1 || useradd --system --home "$DIR" --shell /usr/sbin/nologin "$SVC_USER"

echo "==> 3/5 Settings file"
write_env=1
if [ -f "$ENVF" ]; then
  read -r -p "   $ENVF already exists. Re-enter the secrets? [y/N] " a </dev/tty || a=""
  case "$a" in [yY]*) write_env=1 ;; *) write_env=0 ;; esac
fi
if [ "$write_env" = 1 ]; then
  ask() { local v; read -r -s -p "   $1: " v </dev/tty; echo >&2; printf '%s' "$v"; }
  echo "   Paste each value and press Enter (typing is hidden)."
  SECRET=$(ask "Supabase secret key (sb_secret_…, the 'default' one)")
  R2ID=$(ask "R2 Access Key ID (kahani-server token)")
  R2SECRET=$(ask "R2 Secret Access Key (kahani-server token)")
  case "$SECRET" in sb_secret_*) ;; *) echo "   That does not look like an sb_secret_ key. Stopping."; exit 1 ;; esac
  umask 077
  cat > "$ENVF" <<EOF
SUPABASE_URL=$SUPABASE_URL
SUPABASE_SECRET_KEY=$SECRET
R2_ACCOUNT_ID=$R2_ACCOUNT_ID
R2_ACCESS_KEY_ID=$R2ID
R2_SECRET_ACCESS_KEY=$R2SECRET
R2_BUCKET=$R2_BUCKET
MEDIA_BASE_URL=$MEDIA_BASE_URL
EOF
fi
chown -R "$SVC_USER":"$SVC_USER" "$DIR"
chmod 600 "$ENVF"

echo "==> 4/5 Test pass (one queued job, or 'nothing to do')"
sudo -u "$SVC_USER" bash -c "cd '$MEDIA' && set -a && . ./.env && set +a && python3 package_incoming.py --once" || {
  echo "   The test pass failed. Check the three secrets (re-run this script and answer y), then try again."; exit 1; }

echo "==> 5/5 Installing the always-on service"
cat > /etc/systemd/system/kahani-packager.service <<EOF
[Unit]
Description=Kahani video packaging worker
After=network-online.target
Wants=network-online.target

[Service]
User=$SVC_USER
WorkingDirectory=$MEDIA
EnvironmentFile=$ENVF
ExecStart=/usr/bin/python3 package_incoming.py --interval 15
Restart=always
RestartSec=10
Nice=10

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now kahani-packager >/dev/null
systemctl restart kahani-packager
sleep 2
systemctl --no-pager --lines=0 status kahani-packager | head -3

cat <<'EOF'

Done. The packager now checks for new uploads every 15 seconds.
  Live log:     journalctl -u kahani-packager -f
  Restart:      sudo systemctl restart kahani-packager
  Update code:  sudo bash /opt/kahani/backend/media/install_packager.sh   (answer N to keep your secrets)
EOF
