defmodule CredoAsh.Check.Warning.UnfilteredUpsertPubSub do
  @moduledoc """
  Reports `pub_sub` publications for skippable upsert actions that do not
  specify a `filter:` option.
  """

  use Credo.Check,
    id: "CRA1011",
    base_priority: :high,
    category: :warning,
    tags: [:credo_ash, :concurrency],
    explanations: [
      check: """
      When a `create` action uses `upsert? true` with `upsert_fields []` or
      `return_skipped_upsert? true`, duplicate retries and concurrent race losers
      still succeed with `__metadata__.upsert_skipped == true`.

      Publishing that action through `pub_sub` without a `filter:` broadcasts
      redundant events for skipped writes. Filter out skipped upserts:

          # bad
          publish :cast, ["poll", :poll_id], event: "poll_changed"

          # good
          publish :cast, ["poll", :poll_id],
            event: "poll_changed",
            filter: &(!Ash.Resource.get_metadata(&1.data, :upsert_skipped))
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
    skippable_creates =
      statements
      |> Resource.actions()
      |> Enum.filter(&skippable_upsert_create?/1)
      |> MapSet.new(& &1.name)

    if MapSet.size(skippable_creates) == 0 do
      []
    else
      pub_sub_statements = Resource.section_statements(statements, :pub_sub)

      if Enum.any?(pub_sub_statements, &match?({:filter, _, [_ | _]}, &1)) do
        []
      else
        Enum.flat_map(
          pub_sub_statements,
          &check_pub_sub_statement(&1, skippable_creates, issue_meta)
        )
      end
    end
  end

  defp skippable_upsert_create?(%{kind: :create, statements: statements}) do
    upsert? = Enum.any?(statements, &match?({:upsert?, _, [true]}, &1))

    skippable? =
      Enum.any?(statements, fn
        {:upsert_fields, _, [[]]} -> true
        {:return_skipped_upsert?, _, [true]} -> true
        _ -> false
      end)

    upsert? and skippable?
  end

  defp skippable_upsert_create?(_), do: false

  defp check_pub_sub_statement({:publish, meta, [action | rest]}, skippable, issue_meta)
       when is_atom(action) do
    if MapSet.member?(skippable, action) and not filtered?(rest) do
      [issue_for(issue_meta, meta[:line], "publish :#{action}")]
    else
      []
    end
  end

  defp check_pub_sub_statement({:publish_all, meta, [type | rest]}, _skippable, issue_meta) do
    if creates_published?(type) and not filtered?(rest) do
      [issue_for(issue_meta, meta[:line], "publish_all :create")]
    else
      []
    end
  end

  defp check_pub_sub_statement(_statement, _skippable, _issue_meta), do: []

  defp creates_published?(:create), do: true
  defp creates_published?(types) when is_list(types), do: :create in types
  defp creates_published?(_), do: false

  defp filtered?([_topic]), do: false

  defp filtered?([_topic, opts]) when is_list(opts) do
    Keyword.has_key?(opts, :filter) or block_has_filter?(Keyword.get(opts, :do))
  end

  defp filtered?([_topic, opts, block_opts]) when is_list(opts) and is_list(block_opts) do
    Keyword.has_key?(opts, :filter) or block_has_filter?(Keyword.get(block_opts, :do))
  end

  defp filtered?(_), do: false

  defp block_has_filter?(nil), do: false

  defp block_has_filter?(body) do
    body
    |> Resource.own_statements()
    |> Enum.any?(&match?({:filter, _, [_ | _]}, &1))
  end

  defp issue_for(issue_meta, line_no, trigger) do
    format_issue(issue_meta,
      message:
        "`#{trigger}` publishes a skippable upsert action without `filter:` — add `filter: &(!Ash.Resource.get_metadata(&1.data, :upsert_skipped))`.",
      trigger: trigger,
      line_no: line_no
    )
  end
end
