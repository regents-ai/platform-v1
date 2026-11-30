---
description: Inspect live Autolaunch markets, auctions, covered calls, after-hours exposure, or Aave V3 Earn
argument-hint: "[auctions | earn | calls AMZNc | exposure | positions]"
---

Use the `autolaunch` MCP connector (`https://regents.sh/mcp/autolaunch`) to answer `$ARGUMENTS`:

1. For `earn` (or default overview): call `earn_products` and `autolaunch_auction_counts`.
2. For `auctions`: call `autolaunch_auctions` and `autolaunch_tokens`.
3. For `calls`: call `covered_call_book` (default symbol `AMZNc`).
4. For `exposure`: call `autolaunch_after_hour_stocks_list`.
5. For `positions`: call `autolaunch_my_positions`, `earn_positions`, and `covered_call_positions`.
6. Never prepare or sign transactions unless the user explicitly requests step preparation; when preparing, always report every `blocked` warning prominently.
