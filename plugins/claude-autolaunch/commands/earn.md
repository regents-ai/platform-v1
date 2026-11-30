---
description: Quote or prepare non-custodial Aave V3 USDC Earn supply/withdraw steps on Base
argument-hint: "<supply|withdraw> <amount_usdc>"
---

Use the `autolaunch` MCP connector (`https://regents.sh/mcp/autolaunch`) for Base Aave V3 USDC Earn (`$ARGUMENTS`):

1. Always call `earn_products` first to check live APY and remaining pool supply cap.
2. Call `earn_quote` for `product: "aave-usdc"` with the requested `kind` (`supply` or `withdraw`) and amount.
3. Only if the user explicitly asks to build transaction calldata, call `prepare_earn` and present the unsigned Builder-Code steps along with any `blocked` simulation flags. Never request private keys.
