# MCP Gateway Demo — Full Walkthrough

A from-scratch explanation of what we built, why each piece is there, and how the same pattern maps to production. Read this top to bottom once and you'll be able to explain the demo unassisted.

> **Presenting tomorrow?** See `docs/live-demo.md` — it's the minute-by-minute script with exact commands, clicks, and narration. Use this doc for the "why" and the deeper mechanics, use `live-demo.md` for the actual presentation.

---

## 0. Virtual servers, one-minute primer

The single concept that ties this whole demo together. You will get asked about it.

A **virtual server** is a named subset of tools, scoped to a team, published by the gateway as its own MCP endpoint.

```
Real world:
    1 real MCP server (kb_tools on :9000) exposes 2 real tools: search_kb, delete_kb

Gateway layer:
    virtual server "admin-kb-server"    → [search_kb, delete_kb]   → team: mcp-admin
    virtual server "analyst-kb-server"  → [search_kb]              → team: mcp-analyst

Clients never call the real server. They call:
    POST /servers/<virtual-server-uuid>/mcp    with their bearer JWT

The gateway:
    1. verifies the JWT                          → AuthN
    2. checks JWT.teams ⊇ {server.team_id}       → AuthZ (access)
    3. responds with only tools in the server's  → AuthZ (visibility)
       associated_tools list
    4. forwards the call to the real server      → federation
    5. logs the whole thing                      → Audit
```

Mental model: **database views**. One table underneath, many views on top, each filtered differently and granted to different users. Same idea, but for tools.

---

## 1. The problem in one paragraph

LLM agents increasingly call **tools** — databases, knowledge bases, internal APIs — through a protocol called **MCP** (Model Context Protocol). If every agent talks to every tool directly, you have no central place to answer four enterprise questions: *Who is calling? Are they allowed? What did they do? How do we swap a tool without touching every client?* An **MCP Gateway** sits in the middle and answers all four. This demo proves the pattern end-to-end on a laptop, using one open-source gateway (IBM's ContextForge), one local MCP server (a fake knowledge-base service), and two users with different permissions.

---

## 2. Core concepts (plain English)


| Term               | What it actually is                                                                                                                       | Example in this demo                                                                                      |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| **MCP**            | A small JSON-RPC protocol over HTTP/stdio that lets an LLM app discover and call tools. Think "REST, but standardized for AI agents."     | Every message we send has fields like `method: "tools/list"` or `method: "tools/call"`                    |
| **MCP Server**     | A process that exposes one or more tools over MCP.                                                                                        | `kb_tools_server.py` running on `:9000` with two tools: `search_kb` and `delete_kb`                       |
| **MCP Client**     | Anything that speaks MCP to invoke tools. Usually an LLM agent; for us, `curl` / MCP Inspector / our `run-demo.sh`.                       | `run-demo.sh`, the Admin UI, MCP Inspector                                                                |
| **MCP Gateway**    | A stateful proxy between clients and servers. Registers servers, exposes a unified MCP endpoint, enforces auth, and logs everything.      | ContextForge on `:4444`                                                                                   |
| **Virtual Server** | A gateway-level "view" over a subset of tools, scoped to a team. Clients hit `/servers/<id>/mcp` and only see tools visible to that team. | `admin-kb-server` (both tools, mcp-admin team) and `analyst-kb-server` (search_kb only, mcp-analyst team) |


**Why a gateway and not just call tools directly?** Without a gateway: every MCP server needs its own auth layer, every client embeds credentials, there's no central audit, and RBAC is duplicated N times. With a gateway: one auth point, one audit log, one policy surface, and tools stay dumb.

---

## 3. The architecture at a glance

```
        ┌──────────────────────┐
        │   MCP Clients        │          ← the things that want to call tools
        │  (curl, Inspector,   │
        │  agents, Claude,…)   │
        └──────────┬───────────┘
                   │ HTTPS + Bearer JWT
                   ▼
 ┌──────────────────────────────────────────┐
 │  MCP Gateway (ContextForge)  :4444       │
 │  ──────────────────────────────────────  │
 │  • AuthN:  verifies JWT                  │   ← Authentication
 │  • AuthZ:  checks team → virtual-server  │   ← Authorization
 │            → tool visibility             │
 │  • Audit:  structured logs per request   │   ← Audit
 │  • Registry: which tools live where      │
 └──────────┬──────────────────┬────────────┘
            │ MCP              │ MCP
            ▼                  ▼
 ┌────────────────┐   ┌────────────────┐
 │ kb_tools MCP   │   │ (future MCP    │
 │ server :9000   │   │  servers…)     │
 │  • search_kb   │   └────────────────┘
 │  • delete_kb   │
 └────────────────┘
```

The gateway is the only thing exposed to clients. MCP servers live behind it and never see credentials directly.

---

## 4. The identity zoo — one table to kill all confusion

There were three different kinds of accounts flying around. Here's all of them in one place.


| #   | Identity                | Type                    | Username / Email                                     | Password           | Role                                                           | Where it's used                                                                                                                                          |
| --- | ----------------------- | ----------------------- | ---------------------------------------------------- | ------------------ | -------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | **Platform admin**      | Bootstrap account       | `cihabo3295@sixoplus.com` *(was `admin@demo.local`)* | `DemoAdmin2026!`   | `platform_admin` — can do anything, manage teams, create users | Used **once** to set up the demo (create teams, register servers, create the two demo users). You generally won't log in as this during the demo itself. |
| 2   | **Demo admin user**     | Local ContextForge user | `admin@demo.example.org`                             | `DemoAdmin1234!`   | `team_admin` of team `mcp-admin`                               | This is the user the **admin client** authenticates as. Sees both tools.                                                                                 |
| 3   | **Demo analyst user**   | Local ContextForge user | `analyst@demo.example.org`                           | `DemoAnalyst1234!` | `developer` of team `mcp-analyst`                              | This is the user the **analyst client** authenticates as. Sees `search_kb` only.                                                                         |
| 4   | Okta admin (optional)   | IdP user                | `cihabo3295@sixoplus.com`                            | `Badbunny23`**     | n/a                                                            | Only relevant if you enable the Okta SSO path. We turned this off for the live demo because of MFA friction.                                             |
| 5   | Okta analyst (optional) | IdP user                | `tayinov910@bmoar.com`                               | `Badbunny23`**     | n/a                                                            | Same — optional SSO path only.                                                                                                                           |


> **Rule of thumb for the demo:** only #2 and #3 matter during the live walkthrough. #1 is the "setup account" used once. #4 and #5 are the optional Okta story and can be ignored.

### Teams


| Team slug     | UUID (in your DB)                  | Members           | Purpose                                               |
| ------------- | ---------------------------------- | ----------------- | ----------------------------------------------------- |
| `mcp-admin`   | `cbe59bdef4174dae9a45812a3b2d386c` | Demo admin user   | Owns the virtual server that exposes both tools       |
| `mcp-analyst` | `1c2e8bbfd2314f2c8bedc728223ab154` | Demo analyst user | Owns the virtual server that exposes only `search_kb` |


### Virtual servers


| Name                | UUID                               | Tools exposed            | Team scope    | MCP endpoint              |
| ------------------- | ---------------------------------- | ------------------------ | ------------- | ------------------------- |
| `admin-kb-server`   | `ec44d44eae40470f97123d13bbe0bed9` | `search_kb`, `delete_kb` | `mcp-admin`   | `/servers/ec44…0bed9/mcp` |
| `analyst-kb-server` | `748ad559229e47da8e4d906e491e0c2e` | `search_kb`              | `mcp-analyst` | `/servers/748a…0c2e/mcp`  |


These UUIDs are also written to `demo-ids.env` so `run-demo.sh` picks them up automatically.

---

## 5. Everything we built, file by file

```
Demo Mcp/mcp-gateway-demo/
├── .env                      # Gateway config: JWT secret, DB path, bootstrap admin creds
├── .env.example              # Template for the above
├── .gitignore                # Ignores secrets, DB, tokens/
├── README.md                 # Top-level quick-start
├── demo-script.md            # Narration for the live demo
├── docker-compose.yml        # Optional containerized setup
├── mcp.db                    # ContextForge's SQLite DB (users, teams, tools, servers, audit)
│
├── mcp-servers/              # Our custom MCP server
│   ├── kb_tools_server.py    # FastMCP app — defines search_kb + delete_kb over 4 fake KBs
│   └── requirements.txt      # mcp>=1.9.0
│
├── docs/
│   ├── okta-setup.md         # Optional: how to wire up Okta SSO
│   └── walkthrough.md        # This file
│
├── tokens/                   # Generated at runtime — not committed
│   ├── admin.jwt
│   └── analyst.jwt
│
├── demo-ids.env              # Generated — virtual server UUIDs
├── reset-schema.sh           # Re-registers the kb-tools gateway (run after editing the server)
└── run-demo.sh               # Single entry point: mint tokens + run all three scenes
```

### What each piece does

`**mcp-servers/kb_tools_server.py**` — A tiny FastMCP app that pretends to be a knowledge-base admin API. It keeps 4 KB records in memory and exposes two tools:

- `search_kb(query) -> {count, hits}` — safe, read-only
- `delete_kb(kb_id) -> {deleted, kb_id, …}` — destructive, should require admin

The server doesn't do any auth — that's the gateway's job. In prod, MCP servers usually run inside a VPC and only trust traffic from the gateway.

`**mcp.db` (ContextForge state)** — SQLite DB with these relevant tables:

- `email_users` — local auth accounts (#1, #2, #3 above)
- `email_teams` — the two teams (`mcp-admin`, `mcp-analyst`)
- `email_team_members` — who belongs to which team
- `roles`, `user_roles` — RBAC role assignments
- `gateways` — registered MCP servers (our `kb-tools` entry pointing at `:9000`)
- `tools` — auto-discovered tools (`search_kb`, `delete_kb`) with input/output schemas
- `servers` — virtual servers
- `server_tool_association` — which tools each virtual server exposes

`**run-demo.sh`** — The single-command demo runner. It:

1. Health-checks gateway + kb server
2. Logs in admin + analyst via `/auth/email/login` → saves JWTs to `tokens/`
3. Calls `/servers/<id>/mcp` four times (admin×admin, admin×analyst, analyst×analyst, analyst×admin) and prints a one-line summary of each response
4. Calls `search_kb` as analyst and `delete_kb` as admin to show tool execution
5. Points you at Terminal 2 for the audit trail

`**reset-schema.sh`** — Only needed if you edit `kb_tools_server.py`. Deletes + re-registers the `kb-tools` gateway and rebuilds the two virtual servers. ContextForge caches tool schemas at registration time, so this is the re-sync step.

---

## 6. How a single request flows end-to-end

This is the part that makes everything click. Trace one call: **"Analyst asks `search_kb` for 'hr' through `analyst-kb-server`."**

```
[1] Client                [2] Gateway                     [3] MCP Server
    |                         |                               |
    |  POST /auth/email/login |                               |
    |  email+password         |                               |
    |------------------------>|  verify hash in email_users   |
    |                         |  mint JWT with:               |
    |                         |    sub: analyst@demo…         |
    |                         |    teams: [mcp-analyst,…]     |
    |                         |    exp:   +7d                 |
    |<------------------------|  return {access_token}        |
    |                         |                               |
    |  POST /servers/748a…/mcp|                               |
    |  Authorization: Bearer  |                               |
    |  body: tools/list       |                               |
    |------------------------>|                               |
    |                         |  ── AuthN: verify JWT sig+exp |
    |                         |  ── AuthZ:                    |
    |                         |      1. load server 748a…     |
    |                         |      2. server.team=mcp-analyst│
    |                         |      3. is mcp-analyst in     |
    |                         |         JWT.teams? YES        |
    |                         |      4. list tools where      |
    |                         |         server_id=748a…       |
    |                         |         → [search_kb]         |
    |                         |  ── Audit: log request        |
    |                         |                               |
    |                         |  (for tools/list, the gateway │
    |                         |   already has cached schemas, │
    |                         |   no upstream call needed)    │
    |<------------------------|  {result: {tools: [search_kb]}}
    |                         |                               |
    |  POST /servers/748a…/mcp|                               |
    |  body: tools/call       |                               |
    |  name=search_kb         |                               |
    |------------------------>|                               |
    |                         |  ── AuthN + AuthZ (same)      |
    |                         |  ── forward to upstream       |
    |                         |------------------------------>|  run function
    |                         |<------------------------------|  {count:1, hits:[…]}
    |                         |  ── Audit: log tool call +    |
    |                         |     response                  |
    |<------------------------|                               |
```

What the analyst **cannot** do:

- `POST /servers/ec44…0bed9/mcp` → gateway sees `server.team=mcp-admin`, JWT teams don't include it, responds **403**
- Call `delete_kb` through `analyst-kb-server` → tool isn't associated with that virtual server, **not found**
- Skip the gateway and hit `:9000` directly → in prod this port would not be reachable; in dev it's a deliberate hole we'd close with a firewall rule

---

## 7. How each AAA pillar is actually enforced

### Authentication (AuthN) — "Who are you?"

- **Mechanism**: Bearer JWT in the `Authorization` header.
- **Issuer for this demo**: the gateway itself via `POST /auth/email/login`. It checks bcrypt-hashed passwords in `email_users`.
- **Token contents** (you can paste `tokens/admin.jwt` into jwt.io):
  ```json
  {
    "sub":  "admin@demo.example.org",
    "iss":  "mcpgateway",
    "aud":  "mcpgateway-api",
    "exp":  <7 days out>,
    "teams": [
      {"slug": "mcp-admin", "role": "member", …},
      {"slug": "demo-admins-team", "role": "owner", …}
    ],
    "namespaces": ["user:admin@…", "team:mcp-admin", "public"],
    "scopes": {"permissions": ["*"], …}
  }
  ```
- **No token → 401.** We prove this in Scene 1 of `run-demo.sh`.
- **Production swap**: replace `/auth/email/login` with an IdP (Okta/Azure AD/Auth0). The gateway accepts JWTs signed by the IdP's public key and maps the IdP's group claim to the same `teams` concept. `docs/okta-setup.md` shows the Okta wiring.

### Authorization (AuthZ) — "Are you allowed?"

Enforced at **two levels**:

1. **Virtual-server level** (coarse). Each virtual server has a `team_id`. The gateway compares it against the JWT's `teams` array. Mismatch → 403 before any tool code runs. This is how cross-team access is blocked.
2. **Tool visibility within a virtual server** (fine). The `server_tool_association` table says which tools each virtual server exposes. When a client calls `tools/list`, only associated tools come back. That's why the analyst's `tools/list` returns just `search_kb`, even though `delete_kb` exists in the registry.

Together these give us **least-privilege RBAC**: we model "who can see what tools" as team membership + virtual-server composition, with no code changes in the MCP server itself.

**Production swap**: the same model works — teams come from your IdP's groups, roles come from your directory, virtual servers are authored by platform engineering. You'd add policy engines (OPA/Cedar) only if you need attribute-based rules beyond "team X gets server Y."

### Audit — "What happened?"

Terminal 2 (the gateway) emits a structured JSON log line for every request. Each line includes:

- timestamp, correlation id
- subject (`admin@…` / `analyst@…` / anonymous)
- resource (`/servers/<id>/mcp`, method `tools/list` / `tools/call`)
- decision (200 / 401 / 403) and, for denies, the reason
- for tool calls, the tool name and (optionally) arguments

Key lines to point at during the demo:

```
INFO  [auth] Authenticated user: admin@demo.example.org
WARNING [rbac] Access denied: Server <uuid> is team-scoped to 'mcp-admin',
               token is scoped to teams ['mcp-analyst', …]
INFO  [tool_service] MCP tool call started: delete_kb
INFO  [tool_service] MCP tool call completed: delete_kb (42ms)
```

**Production swap**: pipe these logs into CloudWatch / Splunk / Elastic. Add a dashboard on the `WARNING Access denied` lines as your anomaly signal. Retain per your compliance policy.

---

## 8. How we set this up — the abridged story

You don't need to redo any of this, but knowing the order helps debug issues.

1. **Installed ContextForge** via `uvx` (no Docker needed for local dev).
2. **Ran the gateway** on `:4444`. On first boot it creates `mcp.db` and bootstraps the platform-admin account from `.env` (identity #1).
3. **Wrote `kb_tools_server.py`** with FastMCP and started it on `:9000`.
4. **Registered the KB server with the gateway** via `POST /gateways`. The gateway introspected it (`tools/list` upstream) and stored both tools with their schemas.
5. **Created two teams** (`mcp-admin`, `mcp-analyst`) via the Admin UI and **two users** (identities #2, #3). Each user got a role in their team.
6. **Created two virtual servers** via `POST /servers/`, each associated with a specific subset of tools and a specific team.
7. **Minted user JWTs** via `POST /auth/email/login`.
8. **Tested the RBAC matrix** with curl: 2 users × 2 virtual servers × 2 outcomes (allow/deny).
9. **Fixed two real issues along the way**:
  - `search_kb` was returning a list but declared a dict schema. Fix: `return {"count": …, "hits": [...]}`.
  - ContextForge rejected `.local` TLD emails. Fix: use `@demo.example.org` (a reserved TLD per RFC 2606).

The scripts `reset-schema.sh` and `run-demo.sh` automate steps 4 and 7–8 so you can reproduce the whole thing in one command.

---

## 9. What `run-demo.sh` prints and what it proves

Every line is a demo talking point.


| Script output                                     | Maps to                                                                 |
| ------------------------------------------------- | ----------------------------------------------------------------------- |
| `✓ gateway up`, `✓ kb server up`                  | Sanity check — both processes running                                   |
| `✓ admin.jwt saved`, `✓ analyst.jwt saved`        | **AuthN** — users can authenticate, tokens issued                       |
| `✓ HTTP 401 (anonymous blocked)`                  | **AuthN** — unauthenticated requests rejected                           |
| `ADMIN → admin-srv: tools = search_kb, delete_kb` | **AuthZ** — admin sees both tools                                       |
| `ADMIN → analyst-srv: DENY`                       | **AuthZ** — cross-team access blocked even for admins (least privilege) |
| `ANALYST → analyst-srv: tools = search_kb`        | **AuthZ** — analyst sees only the safe tool                             |
| `ANALYST → admin-srv: DENY`                       | **AuthZ** — analyst can't reach the admin virtual server                |
| `delete_kb returns {deleted: true, …}`            | Tool execution works through the gateway                                |
| `search_kb returns {count, hits}`                 | Structured outputs flow back intact                                     |
| Audit lines in Terminal 2                         | **Audit** — every one of the above decisions is logged                  |


---

## 10. Mapping this to production

Nothing about the pattern needs to change — what changes is which components are demo-grade vs production-grade. Read this column-by-column.


| Concern                  | Demo version                                               | Production version                                                                                                         |
| ------------------------ | ---------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Gateway                  | ContextForge via `uvx` on laptop                           | Same image in ECS/EKS/AKS, multi-replica behind an ALB                                                                     |
| Gateway state store      | SQLite file                                                | Postgres / RDS; ContextForge supports SQLAlchemy DBs                                                                       |
| Gateway ↔ server network | `localhost`                                                | Private VPC; MCP servers never exposed to the internet                                                                     |
| AuthN                    | Local `email_users` + bcrypt                               | SSO via Okta / Azure AD / Auth0 (OIDC). The gateway validates IdP-signed JWTs and maps group claims to teams.              |
| AuthZ                    | Teams + virtual servers, policy in DB                      | Same model. Add OPA/Cedar if you need attribute-based rules (e.g. "analysts from EU can only query EU KBs").               |
| Audit                    | stdout logs                                                | Forwarded to CloudWatch / Splunk / Elastic; anomaly alerts on denies                                                       |
| Secrets (.env)           | File in repo (gitignored)                                  | Secrets Manager / Key Vault; mounted at runtime                                                                            |
| JWT signing key          | `JWT_SECRET_KEY` shared                                    | Asymmetric keys (RS256) with rotation; public keys published via JWKS                                                      |
| Token lifetime           | 7 days                                                     | Short-lived access token (15m) + refresh token or short-lived IdP-issued token                                             |
| MCP servers              | One Python process on `:9000`                              | Real services (your KB APIs, internal tools) fronted by thin MCP adapters                                                  |
| Adding a tool            | Write a `@mcp.tool()` function, restart, `reset-schema.sh` | Same code pattern. CI registers the server with the gateway; platform engineering wires it into the right virtual servers. |
| Client                   | `curl` / Inspector                                         | LLM agent (Claude Desktop, Cursor, your app) configured with the gateway URL and an IdP-issued token                       |


### What stays the same in production

- The **request flow** in §6.
- The **AAA enforcement model** in §7.
- The **virtual-server pattern** for RBAC (team → server → tools).
- The **API surface** (`/auth/email/login` becomes `/auth/oidc/callback`, but `/servers/<id>/mcp` is identical).

### What you're NOT getting with this demo that you'd want in prod

- Token refresh / rotation
- Rate limiting per user/team
- Output redaction (gateway-level filters for PII in tool responses)
- Cost telemetry per team
- Human-in-the-loop approval for destructive tools (ContextForge has a hook for this)
- High availability / disaster recovery

All of these are configuration on top of the same pattern, not redesigns.

---

## 11. Common "why is this behaving oddly?" moments and their fixes


| Symptom                                                              | Root cause                                                          | Fix                                                              |
| -------------------------------------------------------------------- | ------------------------------------------------------------------- | ---------------------------------------------------------------- |
| `/auth/email/login` returns 400 "invalid email"                      | Email has a `.local` TLD                                            | Use a real-ish TLD like `@demo.example.org`                      |
| `/tools` returns 403 `Required: tools.read`                          | Role was scoped `team` but endpoint requires `personal` or `global` | Update `user_roles.scope` in `mcp.db` — we did this during setup |
| `/servers/<id>/mcp` returns 403 for the wrong user                   | Correct — this **is** the authorization working                     | Point at the audit log line; that's a feature                    |
| `tools/call` returns `Output validation error: 'result' is required` | MCP server's return shape doesn't match its declared schema         | Make the Python function return a dict matching `outputSchema`   |
| Editing `kb_tools_server.py` doesn't change tool behaviour           | Gateway cached the schema at registration                           | Run `reset-schema.sh`                                            |
| Virtual server won't create: "already exists"                        | Old row left in DB from a previous attempt                          | `reset-schema.sh` handles this via sqlite DELETE                 |


---

## 12. TL;DR for your manager

> "We stood up IBM ContextForge as an MCP gateway on localhost, pointed it at a tiny MCP server that exposes two tools (`search_kb` read, `delete_kb` destructive), and modelled two user personas. A single script proves that (a) anonymous requests get 401, (b) authenticated requests get a team-scoped view of tools via virtual servers, (c) cross-team access is denied with a structured reason, and (d) every decision is in the audit log. Swapping local auth for Okta is a config change, not a redesign — the same pattern works in production with Postgres, SSO, and short-lived tokens."

That's the demo, top to bottom. If anything in this doc is still unclear, tell me which section number and I'll rewrite it.