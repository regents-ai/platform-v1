defmodule CredoAsh.Check.Warning.NonAtomicStateTransition do
  @moduledoc """
  Reports `AshStateMachine` `transition_state(...)` changes inside non-atomic
  actions (`require_atomic? false`) that do not set `always_atomic?: true`.
  """

  use Credo.Check,
    id: "CRA1009",
    base_priority: :high,
    category: :warning,
    tags: [:credo_ash, :concurrency],
    explanations: [
      check: """
      When an update action sets `require_atomic? false` (for example to run
      `RequirePairing` or another non-atomic change), `AshStateMachine`'s
      `transition_state/1` silently falls back to an in-memory check that races
      under PostgreSQL `READ COMMITTED`.

      Pass `always_atomic?: true` so PostgreSQL enforces the transition guard in
      the `UPDATE` statement itself.

          # bad
          update :close do
            require_atomic? false
            change transition_state(:closed)
          end

          # good
          update :close do
            require_atomic? false
            change transition_state(:closed), always_atomic?: true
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
    |> Resource.actions()
    |> Enum.filter(&(&1.kind == :update))
    |> Enum.flat_map(&check_action(&1, issue_meta))
  end

  defp check_action(%{name: name, statements: statements}, issue_meta) do
    if Enum.any?(statements, &match?({:require_atomic?, _, [false]}, &1)) do
      Enum.flat_map(statements, &check_statement(&1, name, issue_meta))
    else
      []
    end
  end

  defp check_statement({:change, meta, [{:transition_state, _, _}]}, name, issue_meta) do
    [issue_for(issue_meta, meta[:line], name)]
  end

  defp check_statement({:change, meta, [{:transition_state, _, _}, opts]}, name, issue_meta)
       when is_list(opts) do
    if Keyword.get(opts, :always_atomic?) == true do
      []
    else
      [issue_for(issue_meta, meta[:line], name)]
    end
  end

  defp check_statement(_statement, _name, _issue_meta), do: []

  defp issue_for(issue_meta, line_no, action_name) do
    format_issue(issue_meta,
      message:
        "`transition_state` in non-atomic update `:#{action_name}` is missing `always_atomic?: true` — PostgreSQL will not guard the transition atomically.",
      trigger: "transition_state",
      line_no: line_no
    )
  end
end
