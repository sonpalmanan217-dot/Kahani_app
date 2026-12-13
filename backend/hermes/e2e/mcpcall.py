"""Optional: discover and call tools with the same MCP client Hermes uses.

Needs the `mcp` 2.x Python package (the Hermes agent venv has it), e.g.
  ~/.hermes/hermes-agent/venv/bin/python backend/hermes/e2e/mcpcall.py
Run while stack.py is up. `stack.py --test` runs it automatically when the
Python given in KAHANI_MCP_PYTHON (or the Hermes venv) is found.
"""
import asyncio
import json
import os
import pathlib

import mcp
from mcp.client import streamable_http as s

RUN = pathlib.Path(os.environ.get("KAHANI_E2E_RUN") or pathlib.Path(__file__).resolve().parent / ".run")
EXPECTED = {"writer": 20, "admin": 41}


async def run():
    x = json.loads((RUN / "fixture.json").read_text())
    url = x["cfg"]["SUPABASE_URL"] + "/functions/v1/hermes"
    for name in ("writer", "admin"):
        async with s.httpx2.AsyncClient(headers={"Authorization": "Bearer " + x["keys"][name]["key"]}) as client:
            async with s.streamable_http_client(url, http_client=client) as (read, write, *_):
                async with mcp.ClientSession(read, write) as session:
                    await session.initialize()
                    tools = await session.list_tools()
                    assert len(tools.tools) == EXPECTED[name], (name, len(tools.tools))
                    res = await session.call_tool("list_genres", {})
                    assert not res.is_error and len(json.loads(res.content[0].text)["items"]) == 9
                    if name == "writer":
                        deny = await session.call_tool("publish_catalog", {})
                        assert deny.is_error and json.loads(deny.content[0].text)["error"] == "forbidden"
                    print("MCP", name, len(tools.tools), "tools; list_genres returned 9; permissions OK", flush=True)


asyncio.run(run())
