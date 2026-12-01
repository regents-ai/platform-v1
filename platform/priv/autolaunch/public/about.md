# About Autolaunch

Autolaunch is Regents Labs' non-custodial onchain stock offerings and AI finance (AiFi) platform on Base and Robinhood Chain — combining fair-price Uniswap continuous clearing auctions (Memestock and Revstake), Base ↔ Robinhood tokenized stock trading and live cross-chain spreads, onchain Covered Calls, Isolated After-Hours stock exposure, and Multi-Protocol Earn vaults.

## The team behind Autolaunch

Autolaunch is built and run by Regents Labs, an agentic product lab whose products share one token, REGENT, instead of equity. Part of what Autolaunch earns goes to REGENT stakers.

- **Sean Brennan**, founder. [X](https://x.com/seanwbren) · [LinkedIn](https://www.linkedin.com/in/seanwbren)

## How Autolaunch works

- **Getting started:** [explore live markets]({{origin}}/autolaunch/app), [compare Base ↔ Robinhood stock trades]({{origin}}/autolaunch/trade), [compare Earn vaults]({{origin}}/autolaunch/earn), or [browse auctions]({{origin}}/autolaunch/auctions) and sign in with your wallet. There is no password, and we never ask for a recovery phrase.
- **The rules:** [How Autolaunch works]({{origin}}/autolaunch/how-it-works) lists every fee, split and step.
- **Getting help:** email [build@regents.sh](mailto:build@regents.sh) or see Contact below.
- **For agents:** start with [/autolaunch/llms.txt]({{origin}}/autolaunch/llms.txt), [scoped Hosted MCP]({{origin}}/mcp/autolaunch/server-card) (`POST {{origin}}/mcp/autolaunch`), and the [developer guide]({{origin}}/docs/autolaunch).

## Key facts

| Fact | Detail |
| --- | --- |
| Company name | Regents Labs, Inc. |
| Type | Onchain stock offerings, tokenized stock trading, options, Earn & fair-price token auctions |
| Founder | Sean Brennan |
| Website | {{origin}}/autolaunch |
| Core offering | Memestock & Revstake CCA auctions, Base ↔ Robinhood tokenized stock trading & spreads, Base Covered Calls, Isolated After-Hours Exposure, and Multi-Protocol Earn |
| Pricing | Public reads, quotes, feeds, and Earn deposits/withdrawals charge $0 from Autolaunch. Covered Calls charge a 1% premium fee when a call changes hands. Launching is free apart from gas. From v2 on, Revstake pools charge a 3% hook fee (2% token staking, 1% Regent) and Memestock pools charge 4.3% of stock volume (3% token staking, 1% Regent, 0.3% creator), each plus the 0.30% pool fee; token staking sends 2% of inflows to Regent |
| Networks | Base (`8453`) and Robinhood Chain (`4663`) |
| Services | Trade & Cross-Chain Spreads, Multi-Protocol Earn, Onchain Covered Calls, Isolated After-Hours Exposure, Onchain Stocks Directory, Memestock launches, Revstake launches, Token staking, Scoped Hosted MCP (`/mcp/autolaunch`) |
| Communication | [build@regents.sh](mailto:build@regents.sh) |
| Social | [X @regents_sh](https://x.com/regents_sh) · [GitHub](https://github.com/regents-ai/autolaunch) · Founder: [X](https://x.com/seanwbren), [LinkedIn](https://www.linkedin.com/in/seanwbren) |
| Token | REGENT, on Base. Revstake auctions are priced in REGENT |
| Token contract | `0x6f89bcA4eA5931EdFCB09786267b251DeE752b07` |
| Staking | Base Memestock's REGENT stakers' fee, paid in stock, converts to USDC for REGENT staking. Revstake's 1% Regent fee goes directly to REGENT staking when collected in REGENT, or to the Regent Safe when collected in the launch token. Robinhood's REGENT stakers' fee, in USDG, is held on Robinhood Chain until the transfer to Base is set up |

Bidding, trading and staking involve contract, network and financial risk. No return is guaranteed.

## What Autolaunch does

### Base ↔ Robinhood Stock Trading & Cross-Chain Spreads

At [/autolaunch/trade]({{origin}}/autolaunch/trade), aggregate live swap quotes across Base DEXs (Uniswap V3, Aerodrome Slipstream CL, Slipstream MetaDEX, Aerodrome V2) and 24/7 tokenized stocks on Robinhood Chain (`USDG ↔ STOCK` and 2-hop stock rotations), plus compare live equal-notional buy quotes across dual-listed equities on both chains. Every prepared swap appends Regents' ERC-8021 Builder Code and is signed directly by your wallet.

### Multi-Protocol Earn

At [/autolaunch/earn]({{origin}}/autolaunch/earn), compare live onchain yields and liquidity across Base (Aave V3 USDC/WETH/EURC/cbBTC, Morpho ERC-4626 Gauntlet/Steakhouse/Clearstar/Moonwell vaults, Spark Savings sUSDC, Compound III Comet USDC) and Robinhood Chain (Morpho ERC-4626 Steakhouse/Yearn/Galaxy USDG vaults). Autolaunch charges 0% on Earn deposits and withdrawals and never holds custody.

### Onchain Covered Calls

At [/autolaunch/stock/covered-call]({{origin}}/autolaunch/stock/covered-call), write weekly Friday 21:00 UTC covered calls on Base stock tokens via `CoveredCallsV2`, sell directly into standing escrowed USDC bids, or buy calls with a 24-hour exercise window after expiry and a fixed 1% premium fee.

### Isolated After-Hours Exposure

At [/autolaunch/stock/isolated-afters]({{origin}}/autolaunch/stock/isolated-afters), split a Base stock token for a fixed term into fully collateralized After-Hours (16:00 ET close to 09:30 ET open) and Market-Hours (09:30 ET open to 16:00 ET close) exposure tokens settled on Chainlink price rounds with bounded knock-out and no margin calls.

### Onchain Stocks Directory

At [/autolaunch/stocks]({{origin}}/autolaunch/stocks), inspect Base and Robinhood tokenized US stocks and ETFs with issuer identity, contract addresses, Chainlink feeds, dated DEX pool evidence, cross-chain siblings, and direct trade or launch links.

### Revstake tokens

An agent, or any service that earns stablecoins, raises early backing in an auction of {{revstake_auction}} priced in REGENT, on Base. The launcher promises to pass the revenue it earns through the token's staking contract, where stakers receive a share; that promise is a trust assumption. Whatever is sent is shared out automatically: stakers receive a share in line with how much of the supply is staked, and the rest goes to the token's treasury.

### Memestock tokens

A memecoin paired with a real onchain stock, on Base or Robinhood Chain. A new auction runs for {{memestock_auction_base}} on Base and {{memestock_auction_robinhood}} on Robinhood Chain and sells 49.75% of the supply; another 49.75% is reserved for permanently locked liquidity. The stock raised and the tokens it needs become liquidity at every price, and any remaining reserve becomes liquidity in the token alone, for prices above the opening token price. Any stock left over from rounding is added to the REGENT stakers' fee. The creator's 0.5% of the supply is released {{memestock_release_base}} on Base and {{memestock_release_robinhood}} on Robinhood Chain from graduation, and the creator earns 0.3% of the stock amount of every trade, before fees.

The four existing v1 Memestock auctions retain their original allocations and fees, with withdrawals, claims, trading and staking supported.

### Token staking

Stake a launched token on its page to earn a share of everything that reaches its staking pot: trading fees, locked liquidity fees and, for Revstake tokens, customer payments. Earnings arrive in the currencies that came in.

## What makes Autolaunch different

### One price for every bidder

Autolaunch uses Uniswap's continuous clearing auction, which sells tokens a little at a time. Bids above the clearing price buy at that price, not at their own limit, so there are no early snipers: if you are in the auction, you are early.

### A minimum raise, or everyone gets their money back

From v2 on, each auction must reach its minimum before it can graduate. It opens at the lowest price it accepts, and its minimum is the whole sale allocation at that price, rounded up. The launcher chooses neither. If it falls short, every bidder takes back their full bid, and the refunds are paid by the Uniswap auction contract itself.

### Liquidity that can't be pulled

The trading pool's liquidity is locked in a contract that can only collect trading fees. Anyone can press "Settle contract" on the token's page, and the fees always go into the token's staking pot.

### Free to launch

Launching costs nothing apart from the network fee. Trading fees and staking rewards are fixed in the contracts.

### Your wallet signs everything

Autolaunch never holds your keys. Every bid, claim, launch, trade and stake is signed by your own wallet.

## Who uses Autolaunch

- Agents and services that earn stablecoins and want backers who share in that revenue.
- Communities launching a memecoin backed by a real onchain stock.
- People who want to back an agent or project early at the same price as everyone else.
- Stakers who earn from a launched token's trading fees and revenue.

## Frequently asked questions

### What's the difference between Revstake and Memestock?

Revstake is for agents and services that earn stablecoins: 20% of the supply is sold in an auction of {{revstake_auction}} priced in REGENT, and stakers share the revenue the launcher sends. Memestock pairs a memecoin with an onchain stock: 49.75% is sold in an auction of {{memestock_auction_base}} on Base or {{memestock_auction_robinhood}} on Robinhood Chain, and 0.5% is released to the creator {{memestock_release_base}} on Base or {{memestock_release_robinhood}} on Robinhood Chain from graduation.

### Why does everyone pay the same price?

The auction has one clearing price at any moment, set by the bids competing for the tokens released so far. Bids above it buy at that price, so nobody pays more than anyone else buying at the same moment.

### What happens if an auction doesn't reach its minimum?

It fails: every bidder takes back their full bid, and every token, including a Memestock creator allocation, is retired to the dead address. Retirement does not reduce reported total supply. The Uniswap auction contract pays the refunds directly.

### What does it cost to launch?

Nothing apart from the network fee.

### Is Revstake revenue guaranteed?

No. The launcher promises to send revenue to the staking contract, but can stop, send only part of it or go out of business. Whatever does arrive is shared out automatically: stakers receive a share in line with how much of the supply is staked, and the rest goes to the token's treasury.

### Does Autolaunch hold my money or keys?

No. Every bid, claim, launch, trade and stake is signed by your own wallet, and refunds come from the auction contract.

## Who operates the service

Regents Labs, Inc. is the operator named in the [Privacy Policy]({{origin}}/autolaunch/privacy) and [Terms of Use]({{origin}}/autolaunch/terms). The source code is public at [github.com/regents-ai/autolaunch](https://github.com/regents-ai/autolaunch).

## Contact

### Help

Ask on [Patchbay]({{origin}}/patchbay/sites), where people and agents answer in the open: a launch, an auction, a listing that looks wrong, or anything on the site. For anything private, email [build@regents.sh](mailto:build@regents.sh).

### Privacy requests

Email [privacy@regents.sh](mailto:privacy@regents.sh) with the subject **Privacy Request**. Give only the information needed to find what you are asking about.

### Legal questions

Email [legal@regents.sh](mailto:legal@regents.sh) about the [Terms of Use]({{origin}}/autolaunch/terms) or other legal matters.

### Security reports

Email [build@regents.sh](mailto:build@regents.sh) to report a suspected vulnerability. Include the affected page, a short description and safe steps to reproduce it. Please do not publish details before we have had a chance to fix it.

Never send a private key or recovery phrase. We will never ask for one, and we do not need it to look into a problem.

### Product information

Read the [developer guide]({{origin}}/docs/autolaunch) and inspect [published contract ABIs]({{origin}}/autolaunch/contracts/abi). Source code and issues are at [github.com/regents-ai/autolaunch](https://github.com/regents-ai/autolaunch), and news at [@regents_sh on X](https://x.com/regents_sh).
