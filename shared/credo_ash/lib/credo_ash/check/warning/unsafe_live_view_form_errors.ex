defmodule CredoAsh.Check.Warning.UnsafeLiveViewFormErrors do
  @moduledoc """
  Reports bare non-empty list pattern matches against `FormErrors.details/1`.
  """

  use Credo.Check,
    id: "CRA1012",
    base_priority: :high,
    category: :warning,
    tags: [:credo_ash, :liveview],
    explanations: [
      check: """
      `FormErrors.details/1` can return an empty list `[]` when a target record
      was concurrently deleted or an error carries no field detail. Matching it
      directly against `[%{...} | _]` crashes the LiveView process with
      `MatchError`.

          # bad
          [%{message: why} | _] = FormErrors.details(error)

          # good
          case FormErrors.details(error) do
            [%{message: why} | _] -> why
            [] -> "Something went wrong. Please try again."
          end
      """
    ]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &traverse(&1, &2, issue_meta))
  end

  defp traverse({:=, meta, [lhs, rhs]} = ast, issues, issue_meta) do
    if non_empty_list_pattern?(lhs) and form_errors_details_call?(rhs) do
      {ast, issues ++ [issue_for(issue_meta, meta[:line])]}
    else
      {ast, issues}
    end
  end

  defp traverse(ast, issues, _issue_meta), do: {ast, issues}

  defp non_empty_list_pattern?([_ | _]), do: true
  defp non_empty_list_pattern?(_), do: false

  defp form_errors_details_call?({{:., _, [{:__aliases__, _, parts}, :details]}, _, [_]}) do
    List.last(parts) == :FormErrors
  end

  defp form_errors_details_call?(
         {:|>, _, [_left, {{:., _, [{:__aliases__, _, parts}, :details]}, _, []}]}
       ) do
    List.last(parts) == :FormErrors
  end

  defp form_errors_details_call?(_), do: false

  defp issue_for(issue_meta, line_no) do
    format_issue(issue_meta,
      message:
        "Bare non-empty list match on `FormErrors.details/1` will crash with `MatchError` if it returns `[]` — handle the empty list with `case` or `List.first/1`.",
      trigger: "FormErrors.details",
      line_no: line_no
    )
  end
end
