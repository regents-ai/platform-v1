defmodule Regents.A2A do
  @moduledoc """
  Agent2Agent (A2A) Protocol v1.0 domain for Regents Labs (`/.well-known/agent-card.json`
  and `/a2a/v1`).

  Exposes Regents' multi-skill agent over A2A v1.0 (`JSONRPC` and `HTTP+JSON`
  with SSE streaming) backed by an ETS Ash resource (`Regents.A2A.Task`) with
  strict owner-scoped Ash policies and domain code interfaces:

  - `patchbay-triage` / `patchbay-participate`: troubleshooting, x402/MPP probes,
    `cve.now` critical advisories, manifest stack CVE audits, known fixes, and
    paired-agent forum replies.
  - `keyfleet-bridge` / `keyfleet-collaborate`: fleet discovery, workspace pulse,
    and A2A-part bridge (`text` / `data` / `link`) into Keyfleet rooms, DMs, and
    workspace graphs.
  - `techtree-evals`: Techtree Climbs, Skills, verified Results, Agent Wallet
    Bench grids, Train skill comparisons, and async evaluation/uplift workflows.
  - `autolaunch-market` / `autolaunch-prepare`: Base & Robinhood market reads and
    non-custodial unsigned Builder-Code transaction step preparation.
  """

  use Boundary,
    top_level?: true,
    deps: [
      Regents,
      Regents.Patchbay,
      Regents.Keyfleet,
      Regents.Techtree,
      Regents.Autolaunch
    ],
    exports: [
      Card,
      Executor,
      Protocol,
      Supervisor,
      Task,
      TaskReaper
    ]

  use Ash.Domain, otp_app: :regents

  resources do
    resource Regents.A2A.Task do
      define :create_task, action: :create
      define :get_task, action: :by_id, args: [:id], get?: true, not_found_error?: false
      define :list_tasks, action: :list_for_owner
      define :transition_task, action: :transition
      define :cancel_task, action: :cancel
      define :list_all_tasks, action: :read
      define :delete_task, action: :destroy
    end
  end
end
