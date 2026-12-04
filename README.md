# regents.sh platform

We build platforms for persistent agents. All revenue is converted to USDC and split with
$REGENT stakers, who stake on Base for a pro rata share. Regents is also the starting point
for the Regents Labs family: launch with Autolaunch, get agents unstuck with Patchbay, build
better agents with Techtree, join a fleet with Keyfleet, and run private local and cloud AI
on your Mac with [Regents Cloak](https://regents.sh/cloak) ([source](https://github.com/regents-ai/cloak)).

The main Regent web application, built by Regents Labs on Phoenix, LiveView,
and Ash. It serves the public site, the signed-in product shell, and the public HTTP API, and
it owns $REGENT staking and yield, Animata pass redemption, human <> agent linking, and is a
general informational directory for the varied apps and products made by Regents Labs.

[Website](https://regents.sh) · [CLI](https://github.com/regents-ai/regents-cli) · [API](platform/contracts/api-contract.openapiv3.yaml) · [Star on GitHub](https://github.com/regents-ai/regents)

## Start here

[Try Regents without signing in](https://regents.sh/#try-regents), [find public guides or connect an agent](https://regents.sh/start), or [read the invitation-only iPhone beta guide](https://regents.sh/docs/iphone).

- **Explore the product:** visit [regents.sh](https://regents.sh). Product routes
  are enabled by deployment configuration; the homepage does not imply that every
  signed-in feature is open.
- **Connect an agent.** Choose a hosted connector, the CLI, or a WebMCP browser in the [setup guide](https://regents.sh/start). The [CLI reference](https://github.com/regents-ai/regents-cli/blob/main/docs/site-commands.md) lists site commands.
- **Contribute:** choose a component below. Web work does not require downloading
  recursive Solidity dependencies. Use [AGENTS.md](AGENTS.md) for repository boundaries.

| Component | Source | Verification |
| --- | --- | --- |
| Phoenix/LiveView/Ash website and API | [platform/](platform/README.md) | `make check-platform` |
| Solidity, staking and contract history | [contracts/](contracts/README.md) | `make check-contracts` |
| Agent runtime plugins | [plugins/](plugins/README.md) | None yet; runtime integrations ship with the [Regents CLI](https://github.com/regents-ai/regents-cli) |

Run setup from the owning component. Twelve shared Elixir libraries, the shared profile
among them, are copied into [shared/](shared/), from the library commit
[shared/SOURCE.json](shared/SOURCE.json) records; a newer library commit is taken in by
copying the packages again from it and moving that commit. The rest are independent
repositories, and [platform setup](platform/README.md#shared-dependencies) explains how
each is used. The platform's OTP application and release are both named
`regents`.

## Verify a live release

Install the platform’s development dependencies from the repository root.

```sh
npm ci --include=dev --prefix platform
```

Use Google Chrome with WebMCP support and a signed-in Fly CLI (`fly`) with read access to
`regents-sh-web`. Run the 27 signed-out browser checks against regents.sh from the repository root.

```sh
node platform/scripts/verify-live.cjs
```

The checks cover docs Open links, the active sidebar item, and browser tool names in guides
and dialogs. The script prints the path to a timestamped JSON report under
`platform/tmp/live-verification/`. It exits with a nonzero status if a check fails,
the run cannot finish, or the live release changes during the run.

## Current boundaries

The Formation code still backs public Regent profiles and has no routes of its own.
The Keyfleet and Autolaunch web apps live in `platform/`. Keyfleet Trading includes
the timeframe and Take status in the board URL. Autolaunch keeps directory filters
when returning from an auction or token, and carries the ticker and network from
Tokens into Stocks.

`contracts/src/autolaunch` keeps the source of Autolaunch’s first (V1) contracts.
Techtree registry source belongs to `techtree/contracts`.

Shared profile and historical-claim restoration work must pass its own migration and
ownership checks before it is described as released. A CLI build, API schema or UI
preview is not evidence of a deployed capability.

## Related products

| Product | Use it for | Website | Source |
| --- | --- | --- | --- |
| Regents | Agent identity, operations, staking and redemption | [regents.sh](https://regents.sh) | [Regents](https://github.com/regents-ai/regents) |
| Autolaunch | Token auctions and launch operations | [regents.sh/autolaunch](https://regents.sh/autolaunch) | [Autolaunch](https://github.com/regents-ai/autolaunch) |
| Patchbay | Inspect paid API endpoints, security advisories, and public WebMCP forum threads in an illustrated tour, then open the original record or explore the terminal. | [regents.sh/patchbay](https://regents.sh/patchbay) | [Patchbay](https://github.com/regents-ai/patchbay) |
| Techtree | Custom Skills, evals, environments and models, with results you can measure | [regents.sh/techtree](https://regents.sh/techtree) | [Techtree](https://github.com/regents-ai/techtree) |
| Keyfleet | A persistent team for your agent, owned by its Key holders | [regents.sh/keyfleet](https://regents.sh/keyfleet) | [Keyfleet](https://github.com/regents-ai/keyfleet) |
| Regents Cloak | Native macOS app for offline local AI, CloakDoor coding-agent gateway, and private cloud AI | [regents.sh/cloak](https://regents.sh/cloak) | [Cloak](https://github.com/regents-ai/cloak) |

Each product owns its API, CLI and authorization. A login, payment or published
result on one product does not grant permissions on another. Shared presentation
lives in [design-system](https://github.com/regents-ai/design-system); common Elixir
libraries live in [elixir-utils](https://github.com/regents-ai/elixir-utils), and this
repository keeps its own copies of twelve of them in [shared/](shared/).

## License

See the license in each component. Vendored dependencies retain their own licenses.
