#!/usr/bin/env bash
set -euo pipefail

BIN="${1:-Packages/LocalPlanKit/.build/debug/localplan}"
test -x "${BIN}"

TMPDIR_WORK="$(mktemp -d)"
trap 'rm -rf "${TMPDIR_WORK}"' EXIT

echo "==> Testing --version"
"${BIN}" --version

echo "==> Testing status --json"
STATUS_JSON="$("${BIN}" status --data-dir "${TMPDIR_WORK}" --json)"
STATUS_JSON="${STATUS_JSON}" /usr/bin/python3 -c '
import json, os, sys
data = json.loads(os.environ["STATUS_JSON"])
assert data.get("fts5Enabled") is True, f"fts5Enabled not true: {data}"
print("status ok:", data.get("schemaVersion"), "sqlite", data.get("sqliteVersion"))
'

echo "==> Creating project, issue, and doc"
"${BIN}" project create --key CI --name "CI Smoke" --data-dir "${TMPDIR_WORK}" --json >/dev/null
"${BIN}" issue create --project CI --title "CI Ticket" --priority high --data-dir "${TMPDIR_WORK}" --json >/dev/null
"${BIN}" doc create --project CI --title "CI Doc" --body "Smoke body" --data-dir "${TMPDIR_WORK}" --json >/dev/null

echo "==> Testing watch --from-start --once"
WATCH_OUT="$("${BIN}" watch --from-start --once --data-dir "${TMPDIR_WORK}")"
WATCH_OUT="${WATCH_OUT}" /usr/bin/python3 -c '
import json, os
lines = [l for l in os.environ["WATCH_OUT"].splitlines() if l.strip()]
assert len(lines) == 3, f"expected 3 event lines, got {len(lines)}: {lines}"
types = [json.loads(l)["eventType"] for l in lines]
assert types == ["project.created", "issue.created", "document.created"], f"unexpected event types: {types}"
print("watch ok:", types)
'

echo "==> Testing mcp stdio (initialize & tools/list)"
MCP_OUT="$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | "${BIN}" mcp --data-dir "${TMPDIR_WORK}")"
MCP_OUT="${MCP_OUT}" /usr/bin/python3 -c '
import json, os
lines = [l for l in os.environ["MCP_OUT"].splitlines() if l.strip()]
assert len(lines) == 2, f"expected 2 MCP responses, got {len(lines)}"
init = json.loads(lines[0])["result"]
assert init.get("protocolVersion") == "2024-11-05", f"bad protocolVersion: {init}"
tools = json.loads(lines[1])["result"]["tools"]
assert len(tools) == 16, f"expected 16 MCP tools, got {len(tools)}"
print("mcp ok:", init["protocolVersion"], f"{len(tools)} tools")
'

echo "PASS: CLI smoke tests succeeded."
