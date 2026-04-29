#!/usr/bin/env bash
# End-to-end AAA demo against the running ContextForge gateway.
# Run from: Demo Mcp/mcp-gateway-demo/
#
# Prereqs (in other terminals):
#   Terminal 1: python kb_tools_server.py                (:9000)
#   Terminal 2: uvx --from mcp-contextforge-gateway mcpgateway --host 0.0.0.0 --port 4444
#
# If you changed kb_tools_server.py, run ./reset-schema.sh first.

set -u

GW=http://localhost:4444
ADMIN_EMAIL="admin@demo.example.org"
ADMIN_PASS="DemoAdmin1234!"
ANALYST_EMAIL="analyst@demo.example.org"
ANALYST_PASS="DemoAnalyst1234!"

# Pick up server IDs from reset-schema.sh; fall back to hardcoded demo IDs.
ADMIN_SRV="88790a79119548609d318ef4a79e0016"
ANALYST_SRV="c0da545e5aef4db283f9d524fee6e738"
[ -f demo-ids.env ] && source demo-ids.env

hr() { printf "\n\033[1;36m━━━ %s ━━━\033[0m\n" "$1"; }
ok() { printf "  \033[1;32m✓\033[0m %s\n" "$1"; }
no() { printf "  \033[1;31m✗\033[0m %s\n" "$1"; }
dim() { printf "  \033[2m%s\033[0m\n" "$1"; }

# parse a JSON response from stdin into a one-line summary
summarize() {
  python3 -c '
import sys, json
try:
  d = json.load(sys.stdin)
except Exception as e:
  print("parse-error:", e); sys.exit(0)
if "detail" in d:
  msg = str(d["detail"])
  print("DENY  " + (msg[:100] + "..." if len(msg) > 100 else msg))
elif "result" in d:
  r = d["result"]
  if isinstance(r, dict) and "tools" in r:
    print("tools = " + ", ".join(t["name"] for t in r["tools"]))
  elif isinstance(r, dict) and "structuredContent" in r:
    print("ok    = " + json.dumps(r["structuredContent"]))
  elif isinstance(r, dict) and "content" in r:
    parts = [c.get("text","") for c in r["content"] if c.get("type")=="text"]
    print("content = " + " | ".join(p.replace(chr(10)," ")[:200] for p in parts))
  else:
    print("ok    = " + json.dumps(r)[:200])
else:
  print("other = " + json.dumps(d)[:200])
'
}

call () { # $1=token $2=server_id $3=json
  curl -sL -X POST "$GW/servers/$2/mcp" \
    -H "Authorization: Bearer $1" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    --data-binary "$3"
}

# --- sanity ---------------------------------------------------------------
hr "Sanity"
curl -s -o /dev/null -w "%{http_code}" "$GW/health" | grep -q 200 \
  && ok "gateway up at $GW" \
  || { no "Gateway not reachable. Is Terminal 2 running?"; exit 1; }
curl -s -o /dev/null -w "%{http_code}" "http://localhost:9000/mcp" | grep -qE "200|307|405|406" \
  && ok "kb server up at :9000" \
  || { no "KB server not reachable. Is Terminal 1 running?"; exit 1; }
dim "ADMIN_SRV=$ADMIN_SRV"
dim "ANALYST_SRV=$ANALYST_SRV"

# --- mint tokens ---------------------------------------------------------
hr "Authentication — mint JWTs via /auth/email/login"
mkdir -p tokens

ADMIN_TOKEN=$(curl -s -X POST "$GW/auth/email/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASS\"}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))")
ANALYST_TOKEN=$(curl -s -X POST "$GW/auth/email/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$ANALYST_EMAIL\",\"password\":\"$ANALYST_PASS\"}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))")

[ -z "$ADMIN_TOKEN" ] || [ -z "$ANALYST_TOKEN" ] \
  && { no "Could not mint JWTs. Check demo user creds."; exit 1; }

echo "$ADMIN_TOKEN"   > tokens/admin.jwt
echo "$ANALYST_TOKEN" > tokens/analyst.jwt
ok "admin.jwt   saved"
ok "analyst.jwt saved"

# --- Scene 1: no token -> 401 --------------------------------------------
hr "Scene 1 — no token is rejected"
code=$(curl -sL -o /dev/null -w "%{http_code}" -X POST "$GW/servers/$ADMIN_SRV/mcp" \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"c"}}}')
[ "$code" = "401" ] && ok "HTTP $code (anonymous blocked)" || no "HTTP $code (expected 401)"

# --- Scene 2: Authorization matrix ---------------------------------------
hr "Scene 2 — RBAC matrix (tools/list)"
for combo in "ADMIN|$ADMIN_TOKEN|admin-srv|$ADMIN_SRV" \
             "ADMIN|$ADMIN_TOKEN|analyst-srv|$ANALYST_SRV" \
             "ANALYST|$ANALYST_TOKEN|analyst-srv|$ANALYST_SRV" \
             "ANALYST|$ANALYST_TOKEN|admin-srv|$ADMIN_SRV"; do
  IFS='|' read -r who tok srv_name srv_id <<< "$combo"
  printf "  \033[1m%-8s -> %-12s\033[0m " "$who" "$srv_name"
  call "$tok" "$srv_id" '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' | summarize
done

# --- Scene 2b: actual calls -----------------------------------------------
hr "Scene 2 — tools/call"
printf "  \033[1mANALYST -> analyst-srv -> search_kb(query=hr)\033[0m       "
call "$ANALYST_TOKEN" "$ANALYST_SRV" \
  '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"kb-tools-search-kb","arguments":{"query":"hr"}}}' \
  | summarize

# Pick any kb_id that still exists. The kb server resets to 4 items on restart,
# so this will succeed the first run after a restart, and return not_found on
# repeated runs -- both are valid demo outcomes (the call itself is logged).
printf "  \033[1mADMIN   -> admin-srv   -> delete_kb(kb-sales-003)\033[0m   "
call "$ADMIN_TOKEN" "$ADMIN_SRV" \
  '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"kb-tools-delete-kb","arguments":{"kb_id":"kb-sales-003"}}}' \
  | summarize

# --- Scene 3 --------------------------------------------------------------
hr "Scene 3 — Audit"
dim "Scroll up in Terminal 2. Every line has timestamp · subject · resource · decision:"
dim "  ✓ Authenticated user: {admin,analyst}@demo.example.org"
dim "  WARNING Access denied: Server <uuid> is team-scoped to '…', token is scoped to teams […]"
dim "  INFO [tool_service] MCP tool call started/completed: {search_kb,delete_kb}"

echo
ok "Demo complete."
