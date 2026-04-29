"""KB Tools MCP Server (demo).

A minimal MCP server exposing two tools against an in-memory fake knowledge
base list:

    search_kb(query: str) -> list[dict]   # safe - analysts allowed
    delete_kb(kb_id: str)  -> dict        # dangerous - admin only

Transport: Streamable HTTP on http://localhost:9000/mcp
(ContextForge federates with this URL. Running it as its own process, rather
than stdio-spawned by the gateway, makes the demo narrative clearer: the
manager sees two distinct services and can watch each one's logs.)

Run:
    pip install -r requirements.txt
    python kb_tools_server.py

The server prints every tool call to stdout so you can tail the window during
the demo and show that the MCP server never sees the raw Okta identity - it
only trusts the gateway.
"""

from __future__ import annotations

import datetime as _dt
import sys
from typing import Any

from mcp.server.fastmcp import FastMCP


# ---------------------------------------------------------------------------
# Fake in-memory knowledge base.
# Structure mimics what MAIA's real KB metadata looks like, just enough to
# make the demo output readable.
# ---------------------------------------------------------------------------

KB_ITEMS: list[dict[str, Any]] = [
    {
        "kb_id": "kb-hr-001",
        "name": "HR Policies 2025",
        "owner": "hr-team",
        "doc_count": 42,
        "keywords": ["leave", "benefits", "onboarding", "policy"],
    },
    {
        "kb_id": "kb-eng-002",
        "name": "Engineering Runbooks",
        "owner": "platform-team",
        "doc_count": 87,
        "keywords": ["incident", "runbook", "deployment", "infra"],
    },
    {
        "kb_id": "kb-sales-003",
        "name": "Sales Playbook Q2",
        "owner": "revops",
        "doc_count": 23,
        "keywords": ["pricing", "discount", "objection", "playbook"],
    },
    {
        "kb_id": "kb-legal-004",
        "name": "Contract Templates",
        "owner": "legal",
        "doc_count": 15,
        "keywords": ["nda", "msa", "sow", "contract"],
    },
]


def _log(event: str, **fields: Any) -> None:
    """Print a single-line audit-friendly log line to stdout."""
    ts = _dt.datetime.utcnow().isoformat(timespec="seconds") + "Z"
    parts = [f"[{ts}]", f"event={event}"]
    parts.extend(f"{k}={v!r}" for k, v in fields.items())
    print(" ".join(parts), flush=True, file=sys.stdout)


# ---------------------------------------------------------------------------
# MCP server definition.
# ---------------------------------------------------------------------------

mcp = FastMCP(
    name="kb-tools",
    instructions=(
        "Demo knowledge-base tools. Use search_kb for any read-only lookup. "
        "Use delete_kb only when the user explicitly asks to remove a KB; it "
        "is destructive and requires admin privileges at the gateway."
    ),
    host="0.0.0.0",
    port=9000,
)


@mcp.tool()
def search_kb(query: str) -> dict[str, Any]:
    """Search the knowledge base by a free-text keyword.

    Args:
        query: Keyword to match against KB name, owner or keywords.

    Returns:
        A dict with count and hits (list of matching KB records).
        Empty hits list if nothing matches.
    """
    q = (query or "").strip().lower()
    _log("search_kb.call", query=q)

    if not q:
        _log("search_kb.result", count=len(KB_ITEMS), note="empty-query-returns-all")
        return {"count": len(KB_ITEMS), "hits": list(KB_ITEMS)}

    hits = [
        item
        for item in KB_ITEMS
        if q in item["name"].lower()
        or q in item["owner"].lower()
        or any(q in kw for kw in item["keywords"])
    ]
    _log("search_kb.result", count=len(hits))
    return {"count": len(hits), "hits": hits}


@mcp.tool()
def delete_kb(kb_id: str) -> dict[str, Any]:
    """Delete a knowledge base by ID.

    Destructive. Gateway policy MUST restrict this to admins.

    Args:
        kb_id: The kb_id of the KB to remove (for example kb-hr-001).

    Returns:
        A status dict with deleted=true and kb_id on success,
        or deleted=false with reason=not_found on miss.
    """
    _log("delete_kb.call", kb_id=kb_id)

    for i, item in enumerate(KB_ITEMS):
        if item["kb_id"] == kb_id:
            removed = KB_ITEMS.pop(i)
            _log("delete_kb.result", deleted=True, kb_id=kb_id, name=removed["name"])
            return {"deleted": True, "kb_id": kb_id, "name": removed["name"]}

    _log("delete_kb.result", deleted=False, kb_id=kb_id, reason="not_found")
    return {"deleted": False, "kb_id": kb_id, "reason": "not_found"}


if __name__ == "__main__":
    _log("startup", transport="streamable-http", host="0.0.0.0", port=9000)
    mcp.run(transport="streamable-http")
