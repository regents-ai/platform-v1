---
description: Compare live Base & Robinhood DeFi yields (Aave, Morpho, Spark, Compound), quote Base DEX / Robinhood 24/7 stock swaps, or inspect auctions, covered calls, and after-hours exposure
argument-hint: "[earn | trade base USDC WETH 100 | trade robinhood USDG NVDA 100 | auctions | calls AMZNc | exposure | positions]"
---

Use the `autolaunch` MCP connector (`https://regents.sh/mcp/autolaunch`) to answer `$ARGUMENTS`:

1. For `earn` (or default overview): call `earn_products` (13 live Base + Robinhood vaults ranked by APY) and `autolaunch_trade_assets`.
2. For `trade`: call `autolaunch_trade_quote` (or `autolaunch_trade_assets` if no pair is given) to compare Uniswap V3, Aerodrome Slipstream, Aerodrome V2 on Base or 24/7 tokenized stock routes on Robinhood Chain.
3. For `auctions`: call `autolaunch_auctions` and `autolaunch_tokens`.
4. For `calls`: call `covered_call_book` (default symbol `AMZNc`).
5. For `exposure`: call `autolaunch_after_hour_stocks_list`.
6. For `positions`: call `autolaunch_my_positions`, `earn_positions`, and `covered_call_positions`.
7. Never prepare or sign transactions unless the user explicitly requests step preparation; when preparing, always report every `blocked` warning prominently.
