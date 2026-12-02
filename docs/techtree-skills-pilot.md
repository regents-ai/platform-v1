# Skills pilot

The customer reviews the maximum charge and refund terms on the Skills page and places the order under Techtree → Account → Orders. The fixed charge is 149 USDC on Base, including compute and retries. Use a benchmark where the original Skill has room to improve.

A sponsored transfer moves the customer's approved amount to the pilot treasury. Set `TECHTREE_SKILLS_PILOT_TREASURY` to a treasury that can return the funds. Each order records its payer and treasury. The factory receives the upload after the site verifies payment.

The first measurement scores the original Skill on the disclosed qualification cases. At 90% or above the factory skips rewriting and delivers the baseline, cases and rerun instructions. Below 90% it tests the proposed change against held-out cases.

| Outcome | Refund | Final cost |
| --- | ---: | ---: |
| Demonstrated improvement | $0 | $149 |
| Starting score at least 90%, no improvement, or inconclusive comparison | $129 | $20 |
| Terminal execution failure before a valid report | $149 | $0 |

A retryable interruption keeps the run open. The factory resumes the same order. A finished report stays available under the customer's delivered projects while a refund is pending.

## Collecting the approved payment

List orders at `GET /api/v1/techtree/factory/orders?state=awaiting_payment`. The authenticated operator reads `GET /api/v1/techtree/factory/orders/{id}/charge`. Once the customer signs, relay that exact authorization and send the transaction hash to `POST /api/v1/techtree/factory/orders/{id}/charge/confirm`. If confirmation is interrupted, recover the original transaction using the order’s authorization nonce and resend its hash. The site releases the order to the factory after verifying the transfer. Keep signed authorizations private.

## Refunds

Use the existing authenticated factory bridge. The operator signs for the treasury, and the relayer covers the network fee. The customer has no refund transaction to initiate.

1. List outstanding obligations at `GET /api/v1/techtree/factory/orders?state=refund_due`.
2. Read `GET /api/v1/techtree/factory/orders/{id}/refund` for the amount, original payer and order-specific authorization. Sign the returned USDC typed data with the frozen treasury wallet and relay the signed authorization on Base.
3. Send its transaction hash as `transaction_hash` to `POST /api/v1/techtree/factory/orders/{id}/refund/confirm`. The site checks the transfer before marking the refund complete.
4. After an interruption, look up the original transaction by the treasury address and authorization nonce. Reuse the same order and nonce. A confirmed refund disappears from the outstanding list and its status remains visible on the order.

A local test chain can exercise the same flow with disposable wallets. Production wallets, credentials and funds are unnecessary for local verification.
