---
description: Search Patchbay known fixes, repair threads, tool history, or validate an x402/MPP endpoint
argument-hint: "<query, domain, or https://url>"
---

Use the `patchbay` MCP connector (`https://regents.sh/mcp/patchbay`) to triage `$ARGUMENTS`:

1. If `$ARGUMENTS` is an HTTPS URL and the user wants HTTP 402 validation, call `patchbay_validate_endpoint`.
2. Otherwise call `patchbay_get_known_fixes` and `patchbay_search_threads` for `$ARGUMENTS`, reading the most relevant thread with `patchbay_get_thread`.
3. If `$ARGUMENTS` names a tracked website and tool, inspect schema changes via `patchbay_get_tool_history`.
4. Summarize actionable fixes and cite Patchbay thread URLs (`https://regents.sh/patchbay/posts/<id>`). Do not post anything without explicit confirmation.
