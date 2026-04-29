# MCP Gateway + Okta Demo (ContextForge)

A small, self-contained demo that shows a manager **why** an MCP Gateway is
worth having.

```
MCP Inspector / curl  --->  ContextForge Gateway  --->  kb_tools_server.py
   (client, carries JWT)       (stateful proxy)           (local MCP server)
                                     |
                                     v
                                 Okta OIDC
                                 (optional SSO)
```

The demo hits all three pillars from the kickoff email:

1. **Authentication** — every client authenticates with a JWT. The JWT can be
   minted by logging in with an Okta user (SSO) **or** a local ContextForge
   user (fallback — we use this for the live demo because free-tier Okta orgs
   force MFA on every login which isn't demo-friendly).
2. **Authorization** — RBAC at the gateway, enforced per **virtual server**.
   We publish two virtual servers over the same backing MCP server:
   - `admin-kb-server`   → team `mcp-admin`   → both tools.
   - `analyst-kb-server` → team `mcp-analyst` → `search_kb` only.
   Any call to a server you're not a member of is rejected before it reaches
   the backing MCP server.
3. **Audit** — every tool call and every access decision is logged with
   `who / what / when / allow-deny` in the gateway log.

---

## Contents

```
mcp-gateway-demo/
├── README.md                <- you are here
├── demo-script.md           <- 3-scene live walkthrough
├── .env.example             <- ContextForge config (Okta, teams, ports)
├── .env                     <- your filled-in copy (gitignored)
├── docker-compose.yml       <- optional: gateway + kb server in one command
├── docs/
│   └── okta-setup.md        <- one-time Okta Developer org setup
├── mcp-servers/
│   ├── kb_tools_server.py   <- local MCP server: search_kb, delete_kb
│   └── requirements.txt
└── tokens/                  <- JWTs the demo commands issue at runtime (gitignored)
```

---

## Prerequisites

| Tool            | Version   | Install                                              |
| --------------- | --------- | ---------------------------------------------------- |
| Python          | 3.11+     | already on most macs                                 |
| Node.js         | 18+       | for `npx @modelcontextprotocol/inspector`            |
| `uv` / `uvx`    | latest    | `brew install uv`  (or `pipx install uv`)            |
| Free Okta org   | optional  | only for the SSO walkthrough — see `docs/okta-setup.md` |
| Docker (opt.)   | any       | only if you use `docker-compose.yml`                 |

---

## One-time setup

### 1. (Optional) Set up Okta

Only needed if you want the "Continue with Okta" button on the login page.
Follow [`docs/okta-setup.md`](docs/okta-setup.md). You'll get a Client ID,
Client Secret, Issuer URL, and two groups (`mcp-admin`, `mcp-analyst`) that
you paste into `.env`.

Free-tier Okta forces MFA on every login. For a smoother demo, skip this for
now and use the local-user flow below. The architecture is identical — only
the issuer of the JWT differs.

### 2. Fill `.env`

```bash
cd "Demo Mcp/mcp-gateway-demo"
cp .env.example .env
# generate a real JWT secret:
python -c "import secrets; print(secrets.token_hex(48))"
# paste it as JWT_SECRET_KEY in .env
```

If you skipped Okta, leave the `SSO_OKTA_*` lines commented out. The
`PLATFORM_ADMIN_*` + `BASIC_AUTH_*` values are what the demo uses.

### 3. Install the local MCP server

```bash
cd mcp-servers
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
```

---

## Running the demo (three terminals)

### Terminal 1 — KB MCP server

```bash
cd "Demo Mcp/mcp-gateway-demo/mcp-servers"
source .venv/bin/activate
python kb_tools_server.py
# -> [...] event='startup' transport='streamable-http' host='0.0.0.0' port=9000
```

Keep this window visible during the demo — every tool call prints a line here.

### Terminal 2 — ContextForge Gateway

```bash
cd "Demo Mcp/mcp-gateway-demo"
set -a; source .env; set +a
uvx --from mcp-contextforge-gateway mcpgateway --host 0.0.0.0 --port 4444
```

Open <http://localhost:4444/admin>. Log in with `PLATFORM_ADMIN_EMAIL` +
`PLATFORM_ADMIN_PASSWORD` (first login will prompt you to change the
password — that's Okta-style policy, not an error).

### Terminal 3 — the client (curl or MCP Inspector)

You'll use this terminal for everything demo-facing. Leave 1 and 2 running.

---

## Provisioning the demo (do this once, with the gateway running)

### A. Register the backing MCP server

Admin UI → **Gateways** → **Add New Gateway**:

| Field     | Value                         |
| --------- | ----------------------------- |
| Name      | `kb-tools`                    |
| URL       | `http://localhost:9000/mcp`   |
| Transport | Streamable HTTP               |
| Auth      | None                          |

Within a few seconds two tools appear under **Global Tools**:
`kb-tools-search-kb` and `kb-tools-delete-kb`.

### B. Create two teams

Admin UI → **Teams** → **Create New Team**:

- `mcp-admin`
- `mcp-analyst`

Note each team's UUID (click the team, UUID is in the URL and details panel).

### C. Create two local users and put them in the teams

Admin UI → **Users** → **Add User** (twice):

| Email                        | Full name     | Initial password      |
| ---------------------------- | ------------- | --------------------- |
| `admin@demo.example.org`     | Demo Admin    | `DemoAdmin1234!`      |
| `analyst@demo.example.org`   | Demo Analyst  | `DemoAnalyst1234!`    |

> **Important:** use a TLD the gateway's validator accepts (`.example.org`
> works). `.local` will be rejected by `/auth/email/login` with a "reserved
> name" error.

After creating each user, edit the team and add the user as a member:
- `mcp-admin`  → member: `admin@demo.example.org`
- `mcp-analyst` → member: `analyst@demo.example.org`

Then grant each user the baseline role so the RBAC middleware can resolve
permissions for session endpoints (one-time SQL, Ctrl-C the gateway first):

```bash
cd "Demo Mcp/mcp-gateway-demo"
sqlite3 mcp.db <<SQL
-- role_ids: team_admin=de30b9a3-..., developer=bf03b115-...
-- (look them up with: SELECT id, name FROM roles;)
-- Replace the IDs below with what you see in your DB.
INSERT INTO user_roles (id, user_email, role_id, scope, scope_id, granted_by, granted_at, is_active)
VALUES
 (lower(hex(randomblob(16))), 'admin@demo.example.org',
   (SELECT id FROM roles WHERE name='team_admin'),
   'personal',
   (SELECT id FROM email_teams WHERE created_by='admin@demo.example.org' AND is_personal=1),
   'admin@demo.example.org', datetime('now'), 1),
 (lower(hex(randomblob(16))), 'analyst@demo.example.org',
   (SELECT id FROM roles WHERE name='developer'),
   'personal',
   (SELECT id FROM email_teams WHERE created_by='analyst@demo.example.org' AND is_personal=1),
   'analyst@demo.example.org', datetime('now'), 1);
SQL
```

Restart the gateway (Ctrl-C, rerun the `uvx` command).

### D. Create the two virtual servers

Virtual servers are the handles clients actually connect to. Each one has its
own MCP endpoint at `/servers/<id>/mcp`, and its own team visibility.

Log in to the Admin UI as platform admin, grab a JWT for API use:

```bash
cd "Demo Mcp/mcp-gateway-demo"
PT=$(curl -s -X POST http://localhost:4444/auth/email/login \
      -H 'Content-Type: application/json' \
      -d "{\"email\":\"$PLATFORM_ADMIN_EMAIL\",\"password\":\"$PLATFORM_ADMIN_PASSWORD\"}" \
      | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')

# look up the two tool IDs
TOOLS=$(curl -s http://localhost:4444/tools -H "Authorization: Bearer $PT")
SEARCH_ID=$(echo "$TOOLS" | python3 -c "import sys,json; print([t['id'] for t in json.load(sys.stdin) if t['originalName']=='search_kb'][0])")
DELETE_ID=$(echo "$TOOLS" | python3 -c "import sys,json; print([t['id'] for t in json.load(sys.stdin) if t['originalName']=='delete_kb'][0])")

# look up the two team IDs
ADMIN_TEAM=$(sqlite3 mcp.db "SELECT id FROM email_teams WHERE slug='mcp-admin';")
ANALYST_TEAM=$(sqlite3 mcp.db "SELECT id FROM email_teams WHERE slug='mcp-analyst';")

# admin virtual server: both tools, team-scoped to mcp-admin
curl -s -X POST http://localhost:4444/servers/ \
  -H "Authorization: Bearer $PT" -H 'Content-Type: application/json' \
  -d "{\"server\":{\"name\":\"admin-kb-server\",\"description\":\"Admin view: search + delete\",\"associated_tools\":[\"$SEARCH_ID\",\"$DELETE_ID\"],\"visibility\":\"team\",\"team_id\":\"$ADMIN_TEAM\"}}"

# analyst virtual server: only search_kb, team-scoped to mcp-analyst
curl -s -X POST http://localhost:4444/servers/ \
  -H "Authorization: Bearer $PT" -H 'Content-Type: application/json' \
  -d "{\"server\":{\"name\":\"analyst-kb-server\",\"description\":\"Analyst view: search only\",\"associated_tools\":[\"$SEARCH_ID\"],\"visibility\":\"team\",\"team_id\":\"$ANALYST_TEAM\"}}"

# note both UUIDs — you'll paste them into MCP Inspector
curl -s http://localhost:4444/servers -H "Authorization: Bearer $PT" | python3 -m json.tool
```

### E. Issue per-user JWTs (the "client credentials")

```bash
cd "Demo Mcp/mcp-gateway-demo"
mkdir -p tokens

curl -s -X POST http://localhost:4444/auth/email/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"admin@demo.example.org","password":"DemoAdmin1234!"}' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])" > tokens/admin.jwt

curl -s -X POST http://localhost:4444/auth/email/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"analyst@demo.example.org","password":"DemoAnalyst1234!"}' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])" > tokens/analyst.jwt
```

---

## The demo: hitting all three pillars

### Authentication — no token gets you nothing

```bash
curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV_ID/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"curl"}}}'
# -> 401 {"detail":"Not authenticated"}
```

### Authorization — team membership is enforced per virtual server

```bash
ADMIN=$(cat tokens/admin.jwt)
ANALYST=$(cat tokens/analyst.jwt)

# Analyst connecting to the admin server is BLOCKED:
curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV_ID/mcp \
  -H "Authorization: Bearer $ANALYST" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
# -> {"detail":"Access denied: You do not have permission to access this resource using the current token"}

# Analyst connecting to their own server sees only search_kb:
curl -sL -X POST http://localhost:4444/servers/$ANALYST_SRV_ID/mcp \
  -H "Authorization: Bearer $ANALYST" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{}}'
# -> {"result":{"tools":[{"name":"kb-tools-search-kb",...}]}}    (only one tool!)

# Admin sees both tools on the admin server:
curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV_ID/mcp \
  -H "Authorization: Bearer $ADMIN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":4,"method":"tools/list","params":{}}'
# -> {"result":{"tools":[kb-tools-delete-kb, kb-tools-search-kb]}}

# Admin calls delete_kb successfully:
curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV_ID/mcp \
  -H "Authorization: Bearer $ADMIN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"kb-tools-delete-kb","arguments":{"kb_id":"kb-hr-001"}}}'
```

### Audit — every decision is logged

Tail Terminal 2 while running the calls above and you'll see:

```
INFO  [tool_service] MCP tool call started: search_kb
INFO  [tool_service] MCP tool call completed: search_kb
WARN  [token_scoping] Access denied: Server <uuid> is team-scoped to 'mcp-admin',
        token is scoped to teams [..., 'mcp-analyst']
```

Each line has timestamp, subject email (from JWT), tool name, and allow/deny.
That's the audit story for the manager.

---

## MCP Inspector (friendly GUI client)

```bash
npx @modelcontextprotocol/inspector
```

1. Open <http://localhost:6274>.
2. **Transport**: Streamable HTTP.
3. **URL**: `http://localhost:4444/servers/<ADMIN_SRV_ID>/mcp` (or the analyst
   server).
4. **Authorization**: paste `Bearer <contents of tokens/admin.jwt>` (or
   analyst.jwt).
5. Click **Connect** → **List Tools** → **Call Tool**.

Swap the URL + token pair to demo the access-denied path without restarting
anything.

---

## Architecture notes (for the manager Q&A)

**Is the gateway stateful?** Yes — intentionally. It holds:

- The list of federated MCP servers (state).
- User/team/role data (state).
- Short-lived auth cache + per-session scopes (state).
- Audit log (state).

That's the whole point. A stateless pass-through could not enforce RBAC or
produce an audit trail, both of which are enterprise non-negotiables.

**Why put a gateway in front at all?**

1. **Identity** — MCP servers don't speak OIDC. The gateway does, and the
   backing tool server only sees traffic the gateway already authorized.
2. **Policy** — tool-level allow/deny, team scoping, per-server visibility —
   all centralized. No need to re-implement in every MCP server.
3. **Observability** — one choke-point for logs, metrics, OpenTelemetry spans.

**Why virtual servers and not just tool visibility?**

The `/mcp` federation endpoint (unscoped) is an admin/catalog view — it
reveals every registered tool. Real clients should connect to a specific
virtual server at `/servers/<id>/mcp`. That endpoint enforces team scoping
*before* the MCP handshake, so a wrong-team token never reaches tool
invocation at all. Tool-visibility metadata on its own is a defense-in-depth
layer, not the primary enforcement point.

---

## Troubleshooting

| Symptom                                                      | Cause / fix                                                                                                 |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------- |
| `/auth/email/login` returns "reserved name" for `@foo.local` | Pydantic's email validator blocks special-use TLDs. Use `@foo.example.org` instead.                          |
| `GET /tools` → 403 `Insufficient permissions: tools.read`    | Baseline user has no global/personal role. Insert a `team_admin` or `developer` row with `scope='personal'` on the user's personal team (see step C). |
| `GET /tools` → 200 but returns `[]` with a token filter      | `/tools?team_id=…` validates the token was minted with that team scope. Session JWTs don't carry that — use the unscoped call or the MCP endpoint. |
| `tools/list` via `/mcp/` shows every tool to everyone        | Expected. `/mcp/` is the federated catalog view (no RBAC). Point clients at `/servers/<id>/mcp` instead.    |
| Gateway can't see `kb-tools` tools                           | KB server isn't running on `:9000`. `curl http://localhost:9000/mcp/`.                                      |
| `delete_kb` not registered after changing the Python file    | Gateway caches tool schemas at registration. Delete the `kb-tools` gateway in the Admin UI, recreate it.    |
| Okta MFA blocking every demo login                           | Free-tier Okta forces MFA. For the demo, use local users (step C). Keep Okta as a slide-only story.         |

---

## Optional: one-command compose

See `docker-compose.yml`. It runs the gateway and the KB server in two
containers sharing the same `.env`. Useful if you want to demo from a laptop
you didn't set up.
