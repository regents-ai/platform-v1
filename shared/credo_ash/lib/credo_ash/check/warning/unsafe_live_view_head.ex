defmodule CredoAsh.Check.Warning.UnsafeLiveViewHead do
  @moduledoc """
  Reports dynamic `hd/1` calls in LiveViews and LiveComponents (including inside
  `~H` templates) that can crash on empty runtime lists.
  """

  use Credo.Check,
    id: "CRA1013",
    base_priority: :normal,
    category: :warning,
    tags: [:credo_ash, :liveview],
    explanations: [
      check: """
      LiveView assigns and query results can become empty at runtime (for
      example when a paired agent concurrently deletes a record or a list loads
      empty). Calling `hd/1` on a dynamic list crashes the LiveView process with
      `ArgumentError`.

      Use `List.first/1` or pattern match `[first | _]` with an empty-list branch.
      Compile-time module attributes (`hd(@looks)`) and non-empty list literals
      in Elixir code are exempt.

          # bad
          value={hd(@wallets)}

          # good
          value={List.first(@wallets)}
      """
    ]

  @heex_hd_pattern ~r/\b(?:Kernel\.)?hd\(/

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ast = Credo.Code.ast(source_file)

    if live_view_file?(source_file.filename, ast) do
      issue_meta = IssueMeta.for(source_file, params)
      Credo.Code.prewalk(source_file, &traverse(&1, &2, issue_meta))
    else
      []
    end
  end

  defp live_view_file?(filename, ast) do
    String.ends_with?(filename, "_live.ex") or
      String.contains?(filename, "_live/") or
      uses_live_view?(ast)
  end

  defp uses_live_view?(ast) do
    {_ast, found?} =
      Macro.prewalk(ast, false, fn
        {:use, _, [_, kind]} = node, _acc when kind in [:live_view, :live_component] ->
          {node, true}

        {:use, _, [{:__aliases__, _, [:Phoenix, kind]} | _]} = node, _acc
        when kind in [:LiveView, :LiveComponent] ->
          {node, true}

        node, acc ->
          {node, acc}
      end)

    found?
  end

  defp traverse({:hd, meta, [arg]} = ast, issues, issue_meta) do
    if compile_time_non_empty?(arg) do
      {ast, issues}
    else
      {ast, issues ++ [issue_for(issue_meta, meta[:line])]}
    end
  end

  defp traverse(
         {{:., _, [{:__aliases__, _, [:Kernel]}, :hd]}, meta, [arg]} = ast,
         issues,
         issue_meta
       ) do
    if compile_time_non_empty?(arg) do
      {ast, issues}
    else
      {ast, issues ++ [issue_for(issue_meta, meta[:line])]}
    end
  end

  defp traverse({:sigil_H, meta, [{:<<>>, _, parts}, _]} = ast, issues, issue_meta) do
    base_line = meta[:line] || 1
    start_line = if meta[:delimiter] in ["\"\"\"", "'''"], do: base_line + 1, else: base_line
    heex_issues = scan_heex_parts(parts, start_line, issue_meta)
    {ast, issues ++ heex_issues}
  end

  defp traverse(ast, issues, _issue_meta), do: {ast, issues}

  defp compile_time_non_empty?({:@, _, [{_name, _, nil}]}), do: true
  defp compile_time_non_empty?([_ | _]), do: true
  defp compile_time_non_empty?(_), do: false

  defp scan_heex_parts(parts, start_line, issue_meta) do
    {issues, _line} =
      Enum.reduce(parts, {[], start_line}, fn
        chunk, {acc, line} when is_binary(chunk) ->
          lines = String.split(chunk, "\n")

          found =
            lines
            |> Enum.with_index(line)
            |> Enum.filter(fn {text, _line_no} ->
              Regex.match?(@heex_hd_pattern, text) and not comment_line?(text)
            end)
            |> Enum.map(fn {_text, line_no} -> issue_for(issue_meta, line_no) end)

          {acc ++ found, line + length(lines) - 1}

        _other, acc ->
          acc
      end)

    issues
  end

  defp comment_line?(text) do
    trimmed = String.trim(text)
    String.starts_with?(trimmed, "<!--") or String.starts_with?(trimmed, "<%!--")
  end

  defp issue_for(issue_meta, line_no) do
    format_issue(issue_meta,
      message:
        "Dynamic `hd/1` in a LiveView can crash on an empty list — use `List.first/1` or pattern match `[first | _]` with an empty-list branch.",
      trigger: "hd",
      line_no: line_no
    )
  end
end
