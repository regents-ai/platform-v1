defmodule RegentsWeb.Techtree.SwarmVerifySpecs do
  @moduledoc """
  Offline inputs for the Swarm Verify playground. Files are unmodified snapshots
  of formal/techtree (OrderLifecycle), techtree/swarm-verify (TaskLease),
  uplift-factory/formal (FactorySpendLease), and cloak/formal
  (SessionHistoryIsolation), including their recorded traces.
  """

  @directory Application.app_dir(:regents, "priv/techtree/swarm_verify")

  @fixtures [
    {"OrderLifecycle", "OrderLifecycle.cfg", "order-valid.jsonl", "order-stale-cancel-bug.jsonl",
     [
       {"LockCancel", "Recheck payment before cancelling"},
       {"CheckQuoteExpiry", "Require an unexpired quote"},
       {"LockDeliver", "Lock the order during delivery"},
       {"EnforceLane", "Match the project to its order lane"}
     ]},
    {"TaskLease", "TaskLeaseRun.cfg", "late-commit-fenced.jsonl", "late-commit-unfenced.jsonl",
     [{"Fenced", "Accept results only from the current lease"}]},
    {"FactorySpendLease", "FactorySpendLease.cfg", "spend-valid.jsonl", "spend-overbudget.jsonl",
     [
       {"LockReserve", "Reserve GPU spend under a lock"},
       {"ReapOnFailure", "Shut down the VM after failure"},
       {"FencedDeliver", "Allow a single delivery"}
     ]},
    {"SessionHistoryIsolation", "SessionHistoryIsolation.cfg", "session-isolation-valid.jsonl",
     "session-isolation-bypass-bug.jsonl",
     [
       {"RedactAtAdmission", "Redact secrets before Pi writes session JSONL"},
       {"IsolateSessionStore", "Block Pi tools from reading ~/.pi session files"}
     ]}
  ]

  @specs (for {root, config, valid, bug, guards} <- @fixtures do
            inputs =
              for {key, file} <- [tla: root <> ".tla", config: config, valid: valid, bug: bug],
                  into: %{} do
                path = Path.join(@directory, file)
                @external_resource path
                {key, File.read!(path)}
              end

            Map.merge(inputs, %{
              root: root,
              guards: Enum.map(guards, fn {name, label} -> %{name: name, label: label} end)
            })
          end)

  @doc "The four bounded models with their checked configurations and reference observations."
  def all, do: @specs
end
