defmodule CredoAsh.Check.Warning.UpsertNoOpMissingCondition do
  @moduledoc """
  Reports no-op upserts (`upsert? true` with `upsert_fields []`) that omit
  `upsert_condition` or `return_skipped_upsert? true`.
  """

  use Credo.Check,
    id: "CRA1008",
    base_priority: :high,
    category: :warning,
    tags: [:credo_ash, :concurrency],
    explanations: [
      check: """
      An Ash action with `upsert? true` and `upsert_fields []` needs both
      `upsert_condition expr(false)` and `return_skipped_upsert? true`.

      Without both options, PostgreSQL updates nothing on conflict yet Ash
      cannot tell the winning insert from a concurrent race loser
      (`__metadata__.upsert_skipped == true`), causing duplicate audit rows,
      notifications, or side effects.

          # bad
          create :like do
            upsert? true
            upsert_identity :one_per_post
            upsert_fields []
          end

          # good
          create :like do
            upsert? true
            upsert_identity :one_per_post
            upsert_fields []
            upsert_condition expr(false)
            return_skipped_upsert? true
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
    |> Enum.filter(&(&1.kind == :create))
    |> Enum.flat_map(&check_action(&1, issue_meta))
  end

  defp check_action(%{name: name, statements: statements}, issue_meta) do
    with true <- has_call?(statements, :upsert?, [true]),
         line when is_integer(line) <- find_line(statements, :upsert_fields, [[]]) do
      missing =
        []
        |> maybe_add(
          not has_call_name?(statements, :upsert_condition),
          "`upsert_condition expr(false)`"
        )
        |> maybe_add(
          not has_call?(statements, :return_skipped_upsert?, [true]),
          "`return_skipped_upsert? true`"
        )

      case missing do
        [] -> []
        items -> [issue_for(issue_meta, line, name, items)]
      end
    else
      _ -> []
    end
  end

  defp has_call?(statements, fun, args) do
    Enum.any?(statements, &match?({^fun, _, ^args}, &1))
  end

  defp has_call_name?(statements, fun) do
    Enum.any?(statements, &match?({^fun, _, [_ | _]}, &1))
  end

  defp find_line(statements, fun, args) do
    Enum.find_value(statements, fn
      {^fun, meta, ^args} -> meta[:line]
      _ -> nil
    end)
  end

  defp maybe_add(list, true, item), do: list ++ [item]
  defp maybe_add(list, false, _item), do: list

  defp issue_for(issue_meta, line_no, action_name, missing) do
    format_issue(issue_meta,
      message:
        "No-op upsert `:#{action_name}` (`upsert_fields []`) is missing #{Enum.join(missing, " and ")} — concurrent race losers will not set `upsert_skipped: true`.",
      trigger: "upsert_fields",
      line_no: line_no
    )
  end
end
