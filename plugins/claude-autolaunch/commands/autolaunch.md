---
description: Compare live Base & Robinhood DeFi yields (Aave, Morpho, Spark, Compound), quote Base DEX / Robinhood 24/7 stock swaps, or inspect auctions, covered calls, and after-hours exposure
argument-hint: "[opportunities | stocks NVDA | spreads NVDA | strategies | automations | earn | trade base USDC NVDAc 100 | trade robinhood USDG NVDA 100 | auctions | calls AMZNc | exposure | positions]"
---

Use the `autolaunch` MCP connector (`https://regents.sh/mcp/autolaunch`) to answer `$ARGUMENTS`:

- For the default overview or `opportunities`, call `autolaunch_opportunities`. Report which markets are available and give the next read for each.
- For `stocks`, call `autolaunch_stocks` with the search term as `q`. Use `autolaunch_stock` with a symbol to inspect its token address, sibling and available actions.
- For `spreads`, call `autolaunch_trade_spreads` with the requested symbols and cash amount. Show both quote times and any unavailable venue.
- For `strategies`, call `autolaunch_strategy_plan` with the user's goal and amount. Report the assumptions and the receipt each later step requires.
- For `automations`, call `autolaunch_automations`. Show the requested playbook’s UTC schedule, read commands, downloadable `bundle_url` and safety checklist. Schedule it only when the user asks.
- For `earn`, call `earn_products` and compare the available vaults by network, asset, rate and withdrawal liquidity.
- For `trade`: call `autolaunch_trade_quote` (or `autolaunch_trade_assets` if no pair is given) to compare Uniswap V3, Aerodrome Slipstream, Aerodrome V2 on Base or 24/7 tokenized stock routes on Robinhood Chain.
- For `auctions`: call `autolaunch_auctions` and `autolaunch_tokens`.
- For `calls`: call `covered_call_book` (default symbol `AMZNc`).
- For `exposure`: call `autolaunch_after_hour_stocks_list`.
- For `positions`: call `autolaunch_my_positions`, `earn_positions`, and `covered_call_positions`.
- Prepare unsigned steps only on explicit request. Report every `blocked` warning and leave signing to the wallet owner.
