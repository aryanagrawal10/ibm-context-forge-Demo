#!/usr/bin/env bash
# Re-probe the kb_tools MCP server and rebuild the two virtual servers so the
# gateway picks up the latest tool schemas.
#
# Run this after you change kb_tools_server.py and restart Terminal 1.

set -euo pipefail

GW=http://localhost:4444
PLATFORM_EMAIL="${PLATFORM_ADMIN_EMAIL:-cihabo3295@sixoplus.com}"
PLATFORM_PASS="${PLATFORM_ADMIN_PASSWORD:-DemoAdmin2026!}"

echo "→ logging in as platform admin..."
PT=$(curl -s -X POST "$GW/auth/email/login" \
      -H 'Content-Type: application/json' \
      -d "{\"email\":\"$PLATFORM_EMAIL\",\"password\":\"$PLATFORM_PASS\"}" \
      | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))")
[ -z "$PT" ] && { echo "login failed — check PLATFORM_ADMIN_EMAIL / PASSWORD env vars"; exit 1; }

AUTH=( -H "Authorization: Bearer $PT" )

echo "→ deleting the two virtual servers (if present) via SQLite…"
sqlite3 mcp.db "
DELETE FROM server_tool_association WHERE server_id IN (
  SELECT id FROM servers WHERE name IN ('admin-kb-server','analyst-kb-server')
);
DELETE FROM servers WHERE name IN ('admin-kb-server','analyst-kb-server');
"

echo "→ deleting kb-tools gateway (if present)…"
GW_ID=$(curl -s "$GW/gateways" "${AUTH[@]}" \
        | python3 -c "import sys,json
d=json.load(sys.stdin)
for g in d:
    if g['name']=='kb-tools': print(g['id']); break")
if [ -n "$GW_ID" ]; then
  curl -s -X DELETE "$GW/gateways/$GW_ID" "${AUTH[@]}" >/dev/null
  echo "  deleted kb-tools ($GW_ID)"
fi

echo "→ re-registering kb-tools gateway (forces tool rediscovery)…"
curl -s -X POST "$GW/gateways" "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d '{"name":"kb-tools","url":"http://localhost:9000/mcp","transport":"STREAMABLEHTTP"}' \
  >/dev/null
sleep 3

echo "→ discovering new tool IDs…"
SEARCH_ID=$(curl -s "$GW/tools" "${AUTH[@]}" \
            | python3 -c "import sys,json; print([t['id'] for t in json.load(sys.stdin) if t.get('originalName')=='search_kb'][0])")
DELETE_ID=$(curl -s "$GW/tools" "${AUTH[@]}" \
            | python3 -c "import sys,json; print([t['id'] for t in json.load(sys.stdin) if t.get('originalName')=='delete_kb'][0])")
echo "  search_kb=$SEARCH_ID  delete_kb=$DELETE_ID"

echo "→ looking up team UUIDs…"
ADMIN_TEAM=$(sqlite3 mcp.db "SELECT id FROM email_teams WHERE slug='mcp-admin';")
ANALYST_TEAM=$(sqlite3 mcp.db "SELECT id FROM email_teams WHERE slug='mcp-analyst';")
echo "  mcp-admin=$ADMIN_TEAM  mcp-analyst=$ANALYST_TEAM"

echo "→ recreating admin-kb-server…"
ADMIN_SRV_ID=$(curl -s -X POST "$GW/servers/" "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d "{\"server\":{\"name\":\"admin-kb-server\",\"description\":\"Admin view\",\"associated_tools\":[\"$SEARCH_ID\",\"$DELETE_ID\"],\"visibility\":\"team\",\"team_id\":\"$ADMIN_TEAM\"}}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin).get('id',''))")

echo "→ recreating analyst-kb-server…"
ANALYST_SRV_ID=$(curl -s -X POST "$GW/servers/" "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d "{\"server\":{\"name\":\"analyst-kb-server\",\"description\":\"Analyst view\",\"associated_tools\":[\"$SEARCH_ID\"],\"visibility\":\"team\",\"team_id\":\"$ANALYST_TEAM\"}}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin).get('id',''))")

cat > demo-ids.env <<EOF
ADMIN_SRV=$ADMIN_SRV_ID
ANALYST_SRV=$ANALYST_SRV_ID
EOF

echo
echo "✅ done. run-demo.sh will pick these up automatically via demo-ids.env"
echo "  ADMIN_SRV=$ADMIN_SRV_ID"
echo "  ANALYST_SRV=$ANALYST_SRV_ID"
