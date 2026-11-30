---
name: autolaunch-aifi
description: Compare and execute single-player DeFi & AiFi across Base and Robinhood Chain — multi-protocol yield aggregation (Aave V3, Morpho, Spark, Compound III), Base DEX aggregation (Uniswap V3, Aerodrome Slipstream, Aerodrome V2), 24/7 Robinhood tokenized stock routing (25 stocks/ETFs + 2-hop rotations), CCA auctions, covered calls, and isolated after-hours exposure — with non-custodial ERC-8021 Builder-Code steps.
---

# Autolaunch AiFi Skill (`https://regents.sh/autolaunch/app`)

Use the scoped `autolaunch` MCP connector (`https://regents.sh/mcp/autolaunch`) for all Autolaunch market reads and non-custodial transaction preparation.

## Non-Negotiable Safety Rules

1. **Autolaunch is strictly non-custodial**: It prepares unsigned calldata steps with ERC-8021 Builder Codes; it never holds funds or signs transactions. Never paste private keys or seed phrases into tool inputs.
2. **Always quote before preparing**:
   - **Multi-Protocol Earn Aggregator (Base + Robinhood Chain — 13 live vaults across Aave V3, Morpho ERC-4626, Spark Savings sUSDC, Compound III Comet for USDC, USDG, WETH, EURC, cbBTC)**: `earn_products` (ranked highest APY first) → `earn_quote` → `earn_positions` → `prepare_earn`.
   - **Multi-Venue Trade Router (Base DEX Aggregator + Robinhood 24/7 Stock Spot Router — Uniswap V3, Aerodrome Slipstream, Aerodrome V2 + all 25 Robinhood stocks/ETFs including 2-hop stock-to-stock rotations via USDG)**: `autolaunch_trade_assets` → `autolaunch_trade_quote` → `autolaunch_trade_prepare`.
   - **Covered Calls (Base stock options, e.g. `AMZNc`)**: `covered_call_book` → `covered_call_quote` → `covered_call_positions` → `prepare_covered_call`.
   - **Launch Token Swaps & Revenue Payments on Base**: `prepare_swap` / `prepare_payment`.
   - **Isolated After-Hours Exposure**: `autolaunch_after_hour_stocks_list` → `autolaunch_after_hour_stocks_series` → `autolaunch_my_after_hour_stocks` → `autolaunch_after_hour_stocks_prepare`.
   - **CCA Auctions & Staking**: `autolaunch_auctions` / `autolaunch_auction` → `autolaunch_bid_quote` → `autolaunch_bid_prepare` / `autolaunch_robinhood_bid_prepare` / `autolaunch_stake_prepare`.
3. **Inspect `blocked` and simulation results on every prepared step**: Never sign or broadcast steps when `blocked` is non-empty or simulation flags insufficient balance, cap exceeded, or stale deadline.
4. **Confirm explicit operator approval before any onchain broadcast or draft overwrite**: Draft saves (`autolaunch_revstake_draft_save`, `autolaunch_memestock_draft_save`) and launch preparation (`autolaunch_launch_prepare`) mutate state.
5. **Pairing**: Verify identity with `get_identity`. If unpaired, ask the user for a one-use code from `https://regents.sh/pair` and pair with `pair_identity` (`harness: "claude"`).
6. **CLI fallback**: For shell-based workflows, use `regents-cli` (`uv tool install 'regents-cli[browser,mcp]'`) following `https://regents.sh/autolaunch/skill.md`.

## Recurring market reads

Use `regents autolaunch opportunities --json` for market entry points and `regents autolaunch automations list --json` for the schedules, arguments and safety checks. Hosted MCP and WebMCP expose the same reads as `autolaunch_opportunities` and `autolaunch_automations`.

Each catalog entry links its portable SKILL.md in `bundle_url`. For example, download [the spread watch](https://regents.sh/autolaunch/automations/cross-chain-stock-spread-watch.md) to run that read in your UTC scheduler. Subscribe to [RSS](https://regents.sh/autolaunch/feed.xml) or [JSON Feed](https://regents.sh/api/v1/autolaunch/feed.json) for market and playbook discovery.

Use `regents autolaunch trade spreads --symbols NVDA --amount 100 --json` or `autolaunch_trade_spreads` for same-size buy quotes. Report the block times and any unavailable venue. Inspect both stock tokens with `autolaunch_stocks` and request a fresh `autolaunch_trade_quote` before reviewing a trade.

Use `regents autolaunch strategies plan --goal best_stock_execution --symbol NVDA --amount 100 --json` or `autolaunch_strategy_plan` to preview execution. Verify settled proceeds before preparing the next leg. Every transaction requires separate owner review and a wallet signature.
