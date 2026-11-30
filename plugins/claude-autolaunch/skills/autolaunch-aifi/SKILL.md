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
