# Hermes end-to-end test

Runs all 41 Hermes tools for real against a private local copy of the backend:
Postgres (schema.sql + seed.sql), PostgREST, the real `hermes` and `publish-catalog`
handlers in Deno, a fake S3 bucket and ffmpeg packaging. Nothing leaves your
computer and no real key or secret is used.

## Needs

```sh
brew install postgresql@16 postgrest deno ffmpeg
```

If `postgrest` is not on your PATH, point to the binary: `POSTGREST=/path/to/postgrest`.

## Run

From the repository root:

```sh
python3 backend/hermes/e2e/stack.py --test
```

It ends with `E2E PASSED`. It checks:

- discovery (writer key 20 tools, full key 41) and the `kahani.py` command line
- every tool once, including permission denials, stale-edit conflicts and K-code rules
- a writer cannot publish, approve, delete or edit live content
- upload → `finish_upload` → ffmpeg packaging → preview → review → catalog publish
- a revoked key is refused
- the MCP client check (`mcpcall.py`) when a Python with the `mcp` 2.x package is
  found: the Hermes venv (`~/.hermes/hermes-agent/venv/bin/python`) or `KAHANI_MCP_PYTHON`.
  Otherwise it prints `SKIPPED MCP client check`.

To poke around by hand, run `python3 backend/hermes/e2e/stack.py` (no `--test`). It prints
the local endpoint and waits for Enter. In another terminal run `e2e.py` or `mcpcall.py`,
or point Hermes at `backend/hermes/e2e/.run/writer` (a ready `config.yaml` and `.env`).

## Files

| File | What it does |
|---|---|
| `stack.py` | Starts the private stack and issues two **fresh test keys** with `admin_create_agent`. Writes them to `.run/fixture.json`, which is deleted on exit with the database. |
| `edge.ts` | Serves the real handlers and proxies `/rest/v1` to PostgREST. |
| `e2e.py` | Calls every tool through `kahani.py`. Refuses to run against anything but `127.0.0.1`. |
| `mcpcall.py` | Same checks through the official MCP client. |

`.run/` (logs, test keys while running) is git-ignored. Never put a real key here.
