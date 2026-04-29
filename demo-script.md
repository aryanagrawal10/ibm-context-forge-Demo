# Live Demo Script — MCP Gateway AAA

**Audience:** engineering manager. **Length:** ~8 minutes.
**Prereq:** all three terminals from `README.md` are running, the two virtual
servers (`admin-kb-server`, `analyst-kb-server`) exist, and you have the two
JWTs in `tokens/admin.jwt` and `tokens/analyst.jwt`.

Keep four things visible on screen:

1. **Browser tab A** — `http://localhost:4444/admin` (gateway Admin UI, logged
   in as platform admin so you can show the audit view live).
2. **Browser tab B** — `http://localhost:6274` (MCP Inspector).
3. **Terminal 1** — `kb_tools_server.py` logs (shows the MCP server's view).
4. **Terminal 2** — `mcpgateway` logs (shows the gateway's view).

Before starting, export the two server UUIDs in your client shell so commands
are readable on screen:

```bash
export ADMIN_SRV=<admin-kb-server uuid>
export ANALYST_SRV=<analyst-kb-server uuid>
```

---

## Opening line (15 seconds)

> "An MCP server is basically a tool rack for an AI. The moment we let
> multiple users or agents call that rack, three questions matter:
> **who are they, what are they allowed to do, and what did they do?**
> Today's demo shows how an MCP Gateway answers those three questions —
> **Authentication, Authorization, Audit** — without changing a single line
> of the underlying tool code."

Point at the architecture box in the README once, then go straight to Scene 1.

---

## Scene 1 — Authentication (2 min)

**What you're showing:** the gateway refuses anonymous callers and issues a
short-lived JWT after a valid login.

1. In a client terminal, try the MCP endpoint with **no token**:

   ```bash
   curl -sL -o /dev/null -w "%{http_code}\n" -X POST \
     http://localhost:4444/servers/$ADMIN_SRV/mcp \
     -H 'Content-Type: application/json' \
     -H 'Accept: application/json, text/event-stream' \
     --data-binary '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"curl"}}}'
   ```

   **Expected:** `401`.
   **Talking point:** "No token, no session. The gateway didn't even open a
   stream — look at Terminal 1, the MCP server logged nothing."

2. Now log in to exchange credentials for a JWT:

   ```bash
   curl -s -X POST http://localhost:4444/auth/email/login \
     -H 'Content-Type: application/json' \
     -d '{"email":"admin@demo.example.org","password":"DemoAdmin1234!"}' \
     | python3 -m json.tool | head -30
   ```

   **Expected:** a big JSON blob with `access_token`, `teams` (includes
   `mcp-admin`), `expires_in`.
   **Talking point:** "This is a signed JWT that carries team membership,
   namespaces, and scopes. In the Okta flow the exact same token comes out —
   the gateway does the OIDC dance, verifies the ID token, and mints this
   same JWT shape. Our MCP server never sees an Okta identity at all."

3. (Optional flex) switch to **Admin UI tab**, show the **Continue with
   Okta** button on the logged-out login page. Explain you'd normally click
   it, but for the demo you're using local users because free-tier Okta
   forces MFA on every login.

---

## Scene 2 — Authorization (3 min)

**What you're showing:** the **same tool rack** looks different depending on
which team you're in, and the gateway enforces that before the backing MCP
server ever runs.

Use the two pre-minted tokens:

```bash
ADMIN=$(cat tokens/admin.jwt)
ANALYST=$(cat tokens/analyst.jwt)
```

1. **Analyst talks to their own server → only `search_kb` is visible.**

   ```bash
   curl -sL -X POST http://localhost:4444/servers/$ANALYST_SRV/mcp \
     -H "Authorization: Bearer $ANALYST" \
     -H 'Content-Type: application/json' \
     -H 'Accept: application/json, text/event-stream' \
     --data-binary '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
     | python3 -m json.tool
   ```

   **Expected:** one tool only, `kb-tools-search-kb`.
   **Talking point:** "`delete_kb` is simply not on the menu. An LLM agent
   with this token can't even *discover* the dangerous tool."

2. **Analyst tries to cross tenants → blocked at the door.**

   ```bash
   curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV/mcp \
     -H "Authorization: Bearer $ANALYST" \
     -H 'Content-Type: application/json' \
     -H 'Accept: application/json, text/event-stream' \
     --data-binary '{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{}}'
   ```

   **Expected:** `{"detail":"Access denied: You do not have permission to access this resource using the current token"}`
   **Show Terminal 1:** nothing new. Crucial.
   **Talking point:** "Not even a handshake. The gateway checks team scope
   *before* forwarding. The MCP server stays untouched — no attack surface
   grew."

3. **Admin talks to the admin server → both tools.**

   ```bash
   curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV/mcp \
     -H "Authorization: Bearer $ADMIN" \
     -H 'Content-Type: application/json' \
     -H 'Accept: application/json, text/event-stream' \
     --data-binary '{"jsonrpc":"2.0","id":4,"method":"tools/list","params":{}}' \
     | python3 -c "import sys,json; print([t['name'] for t in json.load(sys.stdin)['result']['tools']])"
   ```

   **Expected:** `['kb-tools-delete-kb', 'kb-tools-search-kb']`.

4. **Admin actually calls the destructive tool.**

   ```bash
   curl -sL -X POST http://localhost:4444/servers/$ADMIN_SRV/mcp \
     -H "Authorization: Bearer $ADMIN" \
     -H 'Content-Type: application/json' \
     -H 'Accept: application/json, text/event-stream' \
     --data-binary '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"kb-tools-delete-kb","arguments":{"kb_id":"kb-legal-004"}}}'
   ```

   **Expected:** `{"deleted": true, "kb_id": "kb-legal-004", "name": "Contract Templates"}`.
   **Show Terminal 1:** `delete_kb.call` then `delete_kb.result deleted=True`.
   **Talking point:** "Same code path, different identity, different answer.
   Policy is a config change in the Admin UI, not a redeploy."

---

## Scene 3 — Audit (2 min)

**What you're showing:** every call and every access decision leaves a receipt.

1. Switch to **Terminal 2** (gateway log). Grep is your friend:

   ```bash
   # in the demo, just scroll up in Terminal 2 and highlight
   grep -E "tool call|Access denied|Authenticated" /path/to/saved.log | tail -20
   ```

   You should see, roughly in order:

   ```
   ✓ Authenticated user: analyst@demo.example.org
   [token_scoping] Access denied: Server <admin-srv uuid> is team-scoped to 'mcp-admin',
       token is scoped to teams ['Demo Analyst's Team', 'mcp-analyst']
   [tool_service] MCP tool call started: search_kb
   [tool_service] MCP tool call completed: search_kb
   ✓ Authenticated user: admin@demo.example.org
   [tool_service] MCP tool call started: delete_kb
   [tool_service] MCP tool call completed: delete_kb
   ```

   **Talking point:** "Subject, resource, decision, timestamp. That's the
   audit story a compliance or security reviewer will ask for on day one."

2. Switch to the **Admin UI tab** → **System Logs** (or **Gateway Activity**
   in newer versions) and show the same entries in the UI.

3. (Optional flex) point out the `x-correlation-id` header in one of the
   responses — every request is traceable end-to-end.

---

## Closing (30 seconds)

> "Three wins for ~250 lines of Python and one `uvx` command:
>
> 1. We picked up **Okta-grade authentication** without touching the tool.
> 2. We got **per-team authorization** with a config switch, not a redeploy.
> 3. We got a **full audit trail** for free.
>
> This is exactly the shape we'd want in front of our MAIA KB and workflow
> tools when we expose them to Cowork-style agents."

---

## If something breaks live (fallback plan)

| Break                                  | Recovery                                                                                           |
| -------------------------------------- | -------------------------------------------------------------------------------------------------- |
| JWT expired mid-demo                   | Re-run the two `curl … /auth/email/login` lines from Scene 1 to regenerate `tokens/{admin,analyst}.jwt`. |
| Inspector stays disconnected           | Inspector occasionally caches a bad session; click **Disconnect**, wait 2s, **Connect** again.     |
| KB server crashed                      | Terminal 1 → `python kb_tools_server.py` again. The gateway re-probes on next call.                |
| "Access denied" when admin should work | JWT is stale from before the DB role insert. Mint a new one (Scene 1 step 2).                      |
| Wrong virtual server UUID              | `curl -s http://localhost:4444/servers -H "Authorization: Bearer $PT" | jq -r '.[] | [.id,.name] | @tsv'` |
