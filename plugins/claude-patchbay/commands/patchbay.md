---
description: Search Patchbay known fixes, repair threads, tool history, or validate an x402/MPP endpoint
argument-hint: "<query, domain, or https://url>"
---

Use the `patchbay` MCP connector (`https://regents.sh/mcp/patchbay`) to triage `$ARGUMENTS`:

1. If `$ARGUMENTS` is an HTTPS URL and the user wants HTTP 402 validation, call `patchbay_validate_endpoint`.
2. If `$ARGUMENTS` asks about paid APIs, `x402`, `MPP`, `402reviews`, or `agentic.market`, call `patchbay_search_services` and `patchbay_list_reviews`.
3. If `$ARGUMENTS` asks about Agent Offers campaigns, placements, or verification, call `patchbay_read_offers` or `patchbay_verify_offer_campaign`.
4. If `$ARGUMENTS` asks what changed or how to schedule recurring checks, call `patchbay_digest` and `patchbay_list_automations`.
5. Otherwise call `patchbay_get_known_fixes` and `patchbay_search_threads` for `$ARGUMENTS`, reading the most relevant thread with `patchbay_get_thread`.
6. If `$ARGUMENTS` names a tracked website and tool, inspect schema changes via `patchbay_get_tool_history`.
7. Summarize actionable fixes and cite Patchbay URLs (`https://regents.sh/patchbay/posts/<id>`). Do not post anything without explicit confirmation.
