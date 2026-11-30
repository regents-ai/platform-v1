# Autolaunch (AiFi) Claude Code Plugin (`regents-autolaunch`)

GitHub-hosted Claude Code / Cowork plugin bundle connecting Claude to the scoped **Autolaunch** remote MCP server (`https://regents.sh/mcp/autolaunch`) with non-custodial AiFi execution guardrails and `/autolaunch` + `/earn` slash commands.

Run `/autolaunch opportunities` to find available markets, `/autolaunch stocks NVDA` to compare stock tokens across chains, or `/autolaunch automations` for schedules and read commands.

## Included Components

- **Remote MCP server**: `https://regents.sh/mcp/autolaunch` (scoped Autolaunch market, Earn, covered-call, swap/payment prepare, exposure, and CCA tools + 4 Regents connected-app identity tools; isolated from Patchbay and Keyfleet).
- **Skills**: `autolaunch-aifi`, `regents-workspace`.
- **Commands**: `/autolaunch`, `/earn`.

## Submitting to Claude Directory

Submit via `claude.ai/directory/manage` either:
1. As a **Remote MCP Connector** pointing directly at `https://regents.sh/mcp/autolaunch` (server card: `https://regents.sh/mcp/autolaunch/server-card`), or
2. As a **GitHub-hosted Plugin Bundle** pointing at this `plugins/claude-autolaunch` directory.
