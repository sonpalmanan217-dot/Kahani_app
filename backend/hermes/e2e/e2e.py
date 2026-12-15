#!/usr/bin/env python3
"""Calls all 41 Hermes tools through kahani.py against the stack.py fixture.

Run by `stack.py --test`, or by hand while stack.py is up:
  python3 backend/hermes/e2e/e2e.py            # every tool, both keys
  python3 backend/hermes/e2e/e2e.py --revoke   # then: a revoked key is refused
"""
import datetime
import json
import os
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[2]
RUN = pathlib.Path(os.environ.get("KAHANI_E2E_RUN") or HERE / ".run")
sys.path[:0] = [str(ROOT / "backend/hermes"), str(ROOT / "backend/media"), str(ROOT / "backend/media/tests")]
import kahani  # noqa: E402
import package_incoming  # noqa: E402
import r2  # noqa: E402
from supabase_rest import Supabase, SupabaseError  # noqa: E402
from test_pipeline import make_sample  # noqa: E402
from test_r2 import FAKE_AK, FAKE_SK  # noqa: E402

x = json.loads((RUN / "fixture.json").read_text())
cfg = x["cfg"]
url = cfg["SUPABASE_URL"] + "/functions/v1/hermes"
# Refuse to run against anything but the private local fixture.
assert url.startswith("http://127.0.0.1:") and cfg["R2_ENDPOINT"].startswith("http://127.0.0.1:")
OWNER = "00000000-0000-0000-0000-000000000001"
VIEWER = "00000000-0000-0000-0000-000000000003"
STAFF = "00000000-0000-0000-0000-000000000005"
seen = set()


class Track(kahani.Kahani):
    def call(self, action, **fields):
        value = super().call(action, **fields)
        seen.add(action)
        return value


w, a = (Track(url, x["keys"][name]["key"]) for name in ("writer", "admin"))


def block(api, name, expected_status, **args):
    try:
        api.call(name, **args)
    except kahani.KahaniError as e:
        assert e.status == expected_status, (name, e.status, str(e))
    else:
        raise AssertionError("allowed " + name)


def sql(query):
    env = dict(os.environ, PGHOST=x["host"], PGPORT=x["pgport"], PGUSER="postgres", PGDATABASE="postgres")
    return subprocess.check_output(["psql", "-XAtq", "-v", "ON_ERROR_STOP=1"], input=query, text=True, env=env)


def cli(*args):
    env = dict(os.environ, KAHANI_API_URL=url, KAHANI_AGENT_KEY=x["keys"]["writer"]["key"])
    out = subprocess.check_output([sys.executable, str(ROOT / "backend/hermes/kahani.py"), *args], text=True, env=env)
    return json.loads(out)["data"]


def item(uid):
    return dict(user_id=uid, confirm_user_id=uid)


def everything():
    tools = {t["name"] for t in a.call("describe")["tools"]}
    assert len(tools) == 41, len(tools)
    assert cli("whoami")["id"] == w.call("whoami")["id"]
    assert len(cli("list_genres", "--json", '{"limit":2}')["items"]) == 2
    assert len(w.call("describe")["tools"]) == 20
    before = w.call("preview_catalog")["counts"]
    assert w.call("dashboard")["series"] >= 10
    a.call("analytics", days=7)
    assert a.call("find_users", query="9811112222")[0]["id"] == VIEWER
    assert a.call("find_users", query=VIEWER)[0]["id"] == VIEWER
    assert "display_name" not in a.call("find_users", query=VIEWER)[0]  # viewer-written text stays out
    block(w, "find_users", 403, query=VIEWER)
    date = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=2)).isoformat()
    a.call("grant_premium", **item(VIEWER), until=date)
    assert a.call("get_entitlement", user_id=VIEWER)["source"] == "admin"
    a.call("revoke_premium", **item(VIEWER))
    assert len(a.call("list_admins")) == 2
    block(a, "add_editor", 400, **item(VIEWER))  # an app viewer is never made an editor
    sql("insert into auth.users (id, email, email_confirmed_at) values ('" + STAFF + "', 'staff@example.com', now())"
        " on conflict (id) do nothing;")
    a.call("add_editor", **item(STAFF))
    assert len(a.call("list_admins")) == 3
    block(a, "add_editor", 409, **item(STAFF))
    a.call("remove_editor", **item(STAFF))
    block(a, "remove_editor", 409, **item(OWNER))
    print("Discovery, CLI, analytics, roles, viewer lookup and gifts OK", flush=True)

    g, s, e, h = "qa-genre", "qa-series", "qa-episode", "qa-short"
    a.call("create_genre", id=g, title="एक")
    a.call("update_genre", id=g, title_en="Test A")
    assert a.call("get_genre", id=g)["title_en"] == "Test A"
    all_g = [r["id"] for r in w.call("list_genres")["items"]]
    a.call("reorder_genres", ids=list(reversed(all_g)))
    a.call("reorder_genres", ids=all_g)
    a.call("create_series", id=s, genre=g, title="परीक्षा")
    a.call("update_series", id=s, hidden=True)
    assert w.call("get_series", id=s)["hidden"]
    a.call("update_series", id=s, hidden=False)
    assert w.call("list_series", genre=g, search="परीक्षा")["items"][0]["id"] == s
    block(a, "update_series", 409, id=s, title="bad", expected_updated_at="2023-01-01T00:00:00Z")
    block(a, "delete_genre", 409, id=g, confirm_id=g)
    code = w.call("check_app_code")["suggestion"]
    ep = dict(id=e, episode_number=3, series_id=s, title="परीक्षण", app_code=code, part_label_en="Part 3")
    block(w, "create_episode", 400, **ep, status="published")
    block(w, "create_episode", 400, **ep, media_path="v/abc/pub/master.m3u8")
    r = w.call("create_episode", **ep)
    assert r["status"] == "pending_review" and r["access"] == "free"
    block(w, "create_episode", 409, **ep)
    assert w.call("check_app_code", app_code=code)["episode_id"] == e
    assert w.call("list_episodes", series_id=s, status="pending_review", app_code=code)["items"][0]["id"] == e
    w.call("update_episode", id=e, summary="hello", expected_updated_at=r["updated_at"])
    assert w.call("get_episode", id=e)["summary"] == "hello"
    a.call("renumber_episodes", series_id=s, ids=[e])
    assert w.call("get_episode", id=e)["episode_number"] == 1
    block(w, "review_content", 403, kind="episode", ids=[e], status="published")
    block(a, "review_content", 400, kind="episode", ids=[e], status="published")  # no video yet
    block(w, "publish_catalog", 403)
    block(w, "delete_episode", 403, id=e, confirm_id=e)
    print("Content, approval checks, filters, stale edit conflicts and ordering OK", flush=True)

    ticket = w.call("request_upload", purpose="video", kind="episode", id=e, ext="mp4")
    block(w, "request_upload", 409, purpose="video", kind="episode", id=e, ext="mp4")  # open upload holds it
    block(a, "finish_upload", 404, job_id=ticket["job_id"], status="queued")  # another agent's job
    block(w, "finish_upload", 409, job_id=ticket["job_id"], status="queued")  # nothing uploaded
    w.call("finish_upload", job_id=ticket["job_id"], status="cancelled")
    r2client = r2.R2Client(FAKE_AK, FAKE_SK, "kahani-media", endpoint=cfg["R2_ENDPOINT"], retries=0)
    secret_key = json.loads(cfg["SUPABASE_SECRET_KEYS"])["default"]
    server = Supabase(cfg["SUPABASE_URL"], secret_key)  # packager: sb_secret_ key in apikey only
    video, poster = str(RUN / "clip.mp4"), str(RUN / "poster.jpg")
    make_sample(video, 2)
    subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-i", video, "-frames:v", "1", poster])
    job = w.upload("episode", e, video)
    assert job["status"] == "queued"
    short = w.submit("short", dict(id=h, title="test", series_id=s, episode_id=e), video, poster)
    assert short["status"] == "pending_review"
    assert w.call("list_shorts", series_id=s)["items"][0]["poster_url"].startswith("https://media.example.com/p/short/")
    w.call("update_short", id=h, caption="test")
    assert w.call("get_short", id=h)["caption"] == "test"
    print("Signed PUTs, cross-agent denial, cancellation and upload queues OK", flush=True)

    for kind, target, jid in [("episode", e, job["id"]), ("short", h, short["job"]["id"])]:
        res = package_incoming.process_once(server, r2client, cfg["MEDIA_BASE_URL"], job_id=jid, publish=False)
        assert res and res["status"] == "done"
        assert w.call("list_media_jobs", job_id=jid)["items"][0]["status"] == "done"
        assert w.call("finish_upload", job_id=jid, status="queued")["status"] == "done"
        assert a.call("preview_video", id=target, kind=kind)["protected"]
        block(w, "preview_video", 403, id=target, kind=kind)
        assert w.call("preview_catalog")["counts"][kind + "s"] == before[kind + "s"]
        a.call("review_content", kind=kind, ids=[target], status="published")
        block(w, "update_" + kind, 404, id=target, title="attempted change")
        block(w, "request_upload", 403, purpose="video", kind=kind, id=target, ext="mp4")
        assert w.call("preview_catalog")["counts"][kind + "s"] == before[kind + "s"] + 1
    res = a.call("publish_catalog")
    assert w.call("last_publish")["version"] == res["version"]
    # The packager's publish-catalog call: secret key in apikey, no Bearer.
    assert server.publish_catalog()["ok"] is True
    for bad in (Supabase(cfg["SUPABASE_URL"], cfg["SUPABASE_SERVICE_ROLE_KEY"]),  # legacy key: ignored now
                Supabase(cfg["SUPABASE_URL"], "sb_secret_wrong")):
        try:
            bad.publish_catalog()
            raise AssertionError("publish-catalog accepted a key it must refuse")
        except SupabaseError as err:
            assert err.status == 401, err
    print("New API keys: sb_secret_ in apikey works end to end; legacy / wrong keys refused", flush=True)
    print("Both videos packaged, previewed, reviewed and published; live edits blocked", flush=True)

    for kind, target in [("short", h), ("episode", e), ("series", s), ("genre", g)]:
        block(a, "delete_" + kind, 400, id=target, confirm_id="wrong")
        assert a.call("delete_" + kind, id=target, confirm_id=target)["deleted"] == target
    assert w.call("preview_catalog")["counts"] == before
    assert not tools - seen, tools - seen
    print(len(tools), "of", len(tools), "JSON tools passed against PostgREST + S3", flush=True)


def revoke():
    sql("set role authenticated; set request.jwt.claim.sub='" + OWNER + "';"
        "select public.admin_revoke_agent('" + x["keys"]["writer"]["id"] + "');")
    block(w, "whoami", 401)
    print("Revoked writer key rejected OK", flush=True)


if __name__ == "__main__":
    if "--revoke" in sys.argv[1:]:
        revoke()
    else:
        everything()
