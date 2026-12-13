#!/usr/bin/env python3
"""Private local stack for the Hermes end-to-end test. No real credentials.

Starts, in a throwaway temp directory:
  * Postgres with schema.sql + seed.sql + the SQL test helpers (fake auth users)
  * PostgREST in front of it (service role JWT signed with a random secret)
  * a fake S3 bucket (backend/media/tests/test_r2.FakeS3)
  * Deno serving the real hermes + publish-catalog handlers (edge.ts)
and issues two fresh, test-only agent keys (writer and full access) through
admin_create_agent. They are written to .run/fixture.json, which is deleted
on exit together with the database.

  python3 backend/hermes/e2e/stack.py          # start; press Enter to stop
  python3 backend/hermes/e2e/stack.py --test   # start, run e2e.py (+ MCP check), stop

Needs: initdb/pg_ctl/psql (Postgres 15+), postgrest, deno, ffmpeg.
Set POSTGREST=/path/to/postgrest if it is not on PATH.
"""
import base64
import hashlib
import hmac
import http.server
import json
import os
import pathlib
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[2]  # repo root (backend/hermes/e2e -> .)
RUN = pathlib.Path(os.environ.get("KAHANI_E2E_RUN") or HERE / ".run")
SUPABASE = ROOT / "backend" / "supabase"
sys.path[:0] = [str(ROOT / "backend" / "media"), str(ROOT / "backend" / "media" / "tests")]
from test_r2 import FAKE_AK, FAKE_SK, FakeS3  # noqa: E402

WRITER = ["catalog.read", "drafts.write", "media.upload"]
EVERYTHING = WRITER + ["media.preview", "catalog.edit", "review.write", "catalog.publish", "content.delete",
                       "analytics.read", "users.read", "premium.write", "team.manage"]
OWNER = "00000000-0000-0000-0000-000000000001"  # created by tests/helpers.sql t.setup_users()


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def origin(port):
    return "http://127.0.0.1:" + str(port)


def b64(v):
    return base64.urlsafe_b64encode(v).decode().rstrip("=")


def jwt(secret, role):
    body = b64(b'{"alg":"HS256","typ":"JWT"}') + "." + b64(
        json.dumps({"role": role, "exp": int(time.time()) + 3600}).encode())
    return body + "." + b64(hmac.new(secret.encode(), body.encode(), hashlib.sha256).digest())


def run(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def sql(query):
    return run("psql", "-XAtq", "-v", "ON_ERROR_STOP=1", input=query)


def tool(name, env_var=None):
    path = os.environ.get(env_var) if env_var else None
    path = path or shutil.which(name)
    if not path:
        hint = " (or set " + env_var + ")" if env_var else ""
        sys.exit("missing " + name + hint + ": see backend/hermes/e2e/README.md")
    return path


def wait_port(port, child):
    for _ in range(150):
        if child.poll() is not None:
            break
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.12)
    raise SystemExit("a fixture service failed to start; see the logs in " + str(RUN))


def agent_key(name, scopes):
    return json.loads(sql(
        "set role authenticated; set request.jwt.claim.sub='" + OWNER + "';"
        "select public.admin_create_agent('" + name + "', array" + str(scopes) + ", 1);"))


def mcp_python():
    candidate = os.environ.get("KAHANI_MCP_PYTHON") or str(
        pathlib.Path.home() / ".hermes/hermes-agent/venv/bin/python")
    if not os.access(candidate, os.X_OK):
        return None
    ok = subprocess.run([candidate, "-c", "import mcp.client.streamable_http as s; s.httpx2"],
                        capture_output=True).returncode == 0
    return candidate if ok else None


def main():
    testing = "--test" in sys.argv[1:]
    for name in ("initdb", "pg_ctl", "psql", "pg_config", "deno", "ffmpeg"):
        tool(name)
    postgrest = tool("postgrest", "POSTGREST")
    os.umask(0o077)
    RUN.mkdir(parents=True, exist_ok=True)
    secret = secrets.token_hex(32)
    children = []
    # Test keys and generated media never outlive the run; logs stay for debugging.
    cleanup = [RUN / "fixture.json", RUN / "writer" / ".env", RUN / "admin" / ".env", RUN / "clip.mp4",
               RUN / "poster.jpg"]

    def start(cmd, env, log):
        with open(RUN / log, "w") as out:
            child = subprocess.Popen(cmd, env=env, stdout=out, stderr=out)
        children.append(child)
        return child

    def interrupt(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupt)
    status = 0
    with tempfile.TemporaryDirectory(prefix="kahani-e2e-") as t:
        pg = pathlib.Path(t) / "pg"
        os.environ.update(PGUSER="postgres", PGHOST=t, PGPORT=str(free_port()), PGDATABASE="postgres",
                          PGOPTIONS="-c client_min_messages=warning")
        try:
            run("initdb", "-U", "postgres", "-D", str(pg), "--auth=trust", "-E", "UTF8", "--locale=C")
            run("pg_ctl", "-D", str(pg), "-o", "-k " + t + " -c listen_addresses='' -p " + os.environ["PGPORT"],
                "-l", str(RUN / "postgres.log"), "-w", "start")
            for f in ["tests/stubs/supabase_stub.sql", "schema.sql", "seed.sql", "tests/helpers.sql"]:
                run("psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-f", str(SUPABASE / f))
            sql("select t.setup_users();")
            keys = {"writer": agent_key("e2e writer", WRITER), "admin": agent_key("e2e full access", EVERYTHING)}

            rest_port, fn_port = free_port(), free_port()
            env = dict(os.environ, PGRST_DB_URI="postgresql://postgres@/postgres?host=" + t + "&port=" +
                       os.environ["PGPORT"], PGRST_DB_ANON_ROLE="anon", PGRST_SERVER_HOST="127.0.0.1",
                       PGRST_SERVER_PORT=str(rest_port), PGRST_JWT_SECRET=secret, PGRST_LOG_LEVEL="error",
                       DYLD_LIBRARY_PATH=run("pg_config", "--libdir"))
            wait_port(rest_port, start([postgrest], env, "postgrest.log"))

            s3 = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeS3)
            threading.Thread(target=s3.serve_forever, daemon=True).start()
            cfg = {
                # New API keys, as on a hosted project: everything must use the sb_secret_ key.
                "SUPABASE_SECRET_KEYS": json.dumps({"default": "sb_secret_e2e_" + secrets.token_urlsafe(24)}),
                # Only the gateway stand-in knows this: the service_role JWT it swaps the secret key for.
                "GATEWAY_SERVICE_JWT": jwt(secret, "service_role"),
                # A legacy key signed with the WRONG secret: any code still using it fails loudly.
                "SUPABASE_SERVICE_ROLE_KEY": jwt("not-the-jwt-secret", "service_role"),
                "SUPABASE_URL": origin(fn_port),
                "R2_ACCESS_KEY_ID": FAKE_AK,
                "R2_SECRET_ACCESS_KEY": FAKE_SK,
                "R2_ENDPOINT": origin(s3.server_address[1]),
                "MEDIA_BASE_URL": "https://media.example.com",
                "MEDIA_TOKEN_SECRET": secrets.token_hex(32),
                "TEST_DB": origin(rest_port),
                "TEST_PORT": str(fn_port),
            }
            endpoint = origin(fn_port) + "/functions/v1/hermes"
            # Ready-made Hermes profiles for manual testing (`hermes` with HERMES_HOME=.run/writer).
            for name in keys:
                home = RUN / name
                home.mkdir(exist_ok=True)
                (home / ".env").write_text("KAHANI_AGENT_KEY=" + keys[name]["key"] + "\nKAHANI_API_URL=" +
                                           endpoint + "\n")
                (home / "config.yaml").write_text(
                    'mcp_servers:\n  kahani:\n    url: "' + endpoint + '"\n    headers:\n'
                    '      Authorization: "Bearer ${KAHANI_AGENT_KEY}"\n')
            (RUN / "fixture.json").write_text(json.dumps(
                {"keys": keys, "cfg": cfg, "host": t, "pgport": os.environ["PGPORT"]}))
            deno = ["deno", "run", "--allow-env", "--allow-net=127.0.0.1", str(HERE / "edge.ts")]
            wait_port(fn_port, start(deno, dict(os.environ, **cfg), "edge.log"))
            print("READY: private Postgres + PostgREST + Deno + fake S3 at " + endpoint, flush=True)

            if not testing:
                input("Press Enter to stop.\n")
            else:
                py = [sys.executable, str(HERE / "e2e.py")]
                subprocess.check_call(py)
                mcp = mcp_python()
                if mcp:
                    subprocess.check_call([mcp, str(HERE / "mcpcall.py")])
                else:
                    print("SKIPPED MCP client check: no Python with mcp 2.x (set KAHANI_MCP_PYTHON)", flush=True)
                subprocess.check_call(py + ["--revoke"])
                print("E2E PASSED", flush=True)
        except subprocess.CalledProcessError as error:
            print("E2E FAILED:", " ".join(map(str, error.cmd[:2])), "exited", error.returncode, flush=True)
            status = 1
        except (KeyboardInterrupt, EOFError):
            pass
        finally:
            for child in reversed(children):
                child.terminate()
                try:
                    child.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    child.kill()
            if (pg / "postmaster.pid").is_file():
                subprocess.run(["pg_ctl", "-D", str(pg), "-m", "immediate", "stop"], capture_output=True)
            for f in cleanup:
                if f.exists():
                    f.unlink()
    return status


if __name__ == "__main__":
    sys.exit(main())
