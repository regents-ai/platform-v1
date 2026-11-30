defmodule CredoAsh.Check.Warning.ResourceLevelRequirePairing do
  @moduledoc """
  Reports `RequirePairing` attached inside a resource's top-level `changes do`
  block instead of on explicit user/agent actions.
  """

  use Credo.Check,
    id: "CRA1010",
    base_priority: :high,
    category: :warning,
    tags: [:credo_ash, :concurrency],
    explanations: [
      check: """
      Even with `where: [action_is(...)]`, attaching `RegentAgents.RequirePairing`
      in a resource-level `changes do` block causes Ash to treat every matching
      create/update action as non-atomic at compile time, breaking atomic system
      updates such as `:touch` or counters.

      Attach `RequirePairing` explicitly inside the user/agent actions that need it.

          # bad
          changes do
            change {RegentAgents.RequirePairing, repo: MyApp.Repo}, on: [:create, :update]
          end

          # good
          actions do
            update :rename do
              require_atomic? false
              change {RegentAgents.RequirePairing, repo: MyApp.Repo}
            end
          end
      """
    ]

  alias CredoAsh.Resource

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    source_file
    |> Credo.Code.ast()
    |> Resource.infos()
    |> Enum.flat_map(&check_resource(&1, issue_meta))
  end

  defp check_resource(%{statements: statements}, issue_meta) do
    statements
    |> Resource.section_statements(:changes)
    |> Enum.flat_map(fn
      {:change, meta, [spec | _]} ->
        if require_pairing?(spec) do
          [issue_for(issue_meta, meta[:line])]
        else
          []
        end

      _ ->
        []
    end)
  end

  defp require_pairing?({:__aliases__, _, parts}), do: List.last(parts) == :RequirePairing
  defp require_pairing?({mod_ast, _opts}), do: require_pairing?(mod_ast)
  defp require_pairing?({:{}, _, [mod_ast | _]}), do: require_pairing?(mod_ast)
  defp require_pairing?(_), do: false

  defp issue_for(issue_meta, line_no) do
    format_issue(issue_meta,
      message:
        "`RequirePairing` in resource-level `changes do` forces non-atomicity on internal updates — attach it explicitly to the user/agent actions that require pairing.",
      trigger: "RequirePairing",
      line_no: line_no
    )
  end
end
