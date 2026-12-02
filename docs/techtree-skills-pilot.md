# Running factory orders

Sean manages Skills, Evals, Environments, Models, and Forecasting orders in the [pilot desk](/admin/techtree/pilots). Only the signed-in founder can approve, start, release, or record a refund there. The desk uses the existing admin allowlist plus the single founder identity configured with `TECHTREE_PILOT_FOUNDER_PRIVY_ID`.

1. Open an intake for the customer’s Regent account, or select their existing request. Choose the lane, model tier if applicable, and record the agreed result. Record the call if one took place.
2. Prepare the invoice and request for materials. Send the client the desk’s draft and their private order link, then record that it was sent. Their invoice specifies their paying wallet, the treasury on Base, the maximum charge and the refund terms. A customer can upload materials and authorize payment independently.
3. Relay the customer’s signed authorization for the exact USDC invoice amount through the gas sponsor. The signed request can be retrieved privately from the desk. The site watches the order-specific USDC authorization for a matching transfer. A verified receipt appears in the desk for Sean to confirm, including after reconnecting. The authenticated relay can also submit a known hash at `POST /api/v1/techtree/factory/orders/{id}/charge/confirm`. Resubmitting the same hash is safe.
4. Download the materials, check them against the invoice’s requirements, and approve the exact archive you reviewed. Replacing the archive before the run starts clears that approval.
5. Start Uplift Factory from the order. The budget is expressed in dollars of compute cost, with a maximum for each lane shown below. Sean may choose a lower amount. The factory compares candidate changes on working material until gains level off or the remaining budget cannot cover another session. For Skills, a starting score of at least 90% ends the search and produces a rerunnable baseline.
6. Review the staged report, write an explanation, and choose whether to include the trace of steps, trials, measurements and compute costs. The desk shows when the complete trace exceeds its 2 MiB limit. Release the handoff to the customer’s account and send the prepared message and private link. The customer can rerun the delivered report for every completed outcome.

## Factory prices and compute ceilings

| Lane | Maximum charge | Maximum compute spend |
| --- | ---: | ---: |
| Skills | $149 | $10 |
| Evals | $399 | $30 |
| Environments | $899 | $75 |
| Models, standard | $1,490 | $60 |
| Models, large MoE | $2,990 | $250 |
| Forecasting | $1,790 | $50 |

Before sending a non-Skills invoice, enter the amount retained for a valid diagnostic. The price, diagnostic fee and resulting refund are fixed for that order. Evals purchases a working evaluation suite and its results. An environment requires the agreed number of verified tasks. Model and Forecasting improvement is decided on held-out data.

## Manual refunds for the Skills pilot

| Outcome | Refund | Final cost |
| --- | ---: | ---: |
| Demonstrated improvement | $0 | $149 |
| Starting score at least 90%, no improvement, or inconclusive comparison | $129 | $20 |
| Founder closes the paid order before starting, or the run fails before a valid report | $149 | $0 |

For a refund due, review the original paying wallet and the amount. Sean signs the return from the order’s treasury and uses a sponsor to submit it, then verifies and records the transaction hash in the desk. The app keeps a refund due until it verifies the transfer. A client can still receive and rerun a report while the refund is pending. Retrying uses the same order-specific authorization nonce.

## Operating settings

The Base USDC treasury is set with `TECHTREE_SKILLS_PILOT_TREASURY`. The factory uses its existing authenticated site bridge. Each invoice freezes the treasury and the payer. On the factory machine, set the personal Colab budget policy for the T4 in `UPLIFT_FACTORY_SKILLS_COLAB_POLICY`. Models uses `UPLIFT_FACTORY_MANAGED_MODEL_COLAB_POLICIES`, keyed by `L4` for standard and `H100` for large MoE. Each policy records a current maximum rate and billable runtime. The factory reserves the maximum cost of a session before it starts. If a session cannot fit inside the remaining allowance, the factory requests no additional credits. The Models runner also needs the pinned base weights locally for the baseline and final comparison. A local disposable chain, local response fixture and benchmark archive can exercise the workflow without using client funds or Colab credits.
