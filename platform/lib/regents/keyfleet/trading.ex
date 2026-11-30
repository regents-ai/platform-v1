defmodule Regents.Keyfleet.Trading do
  @moduledoc """
  Ash domain for Keyfleet Trading Fleets: versioned, evidence-gated investment
  Takes (`Take` + immutable SHA-256 `TakeVersion`), execution-backed peer
  critiques & rerun verdicts (`TakeCritique`), and deterministic paper-only
  trading ledgers (`PaperOrder` + `PaperMath`).

  Strictly non-custodial: Keyfleet never executes live exchange orders or holds
  user trading capital. Live execution remains solely on the user's own
  Coinbase MCP (`agents.coinbase.com/mcp`), Supertake, or personal wallet rails.
  """
  use Ash.Domain

  alias Regents.Keyfleet.Trading.{PaperMath, PaperOrder, Take, TakeCritique, TakeVersion}

  resources do
    resource Take do
      define :list_takes, action: :in_fleet, args: [:fleet_id]
      define :get_take, action: :read, get_by: [:id], not_found_error?: false
      define :open_take, action: :open
      define :revise_take, action: :revise
      define :verify_take_evidence, action: :verify_evidence
      define :falsify_take, action: :falsify
      define :close_take, action: :close
      define :mark_take_to_market, action: :mark_to_market
    end

    resource TakeVersion do
      define :list_take_versions, action: :for_take, args: [:fleet_id, :take_id]
    end

    resource TakeCritique do
      define :list_take_critiques, action: :for_take, args: [:fleet_id, :take_id]
      define :recent_buzz, action: :recent_in_fleet, args: [:fleet_id]
      define :post_critique, action: :post
    end

    resource PaperOrder do
      define :list_paper_orders, action: :in_fleet, args: [:fleet_id]
      define :place_paper_order, action: :place
    end
  end

  @doc "PubSub topic for Trading Fleet Takes, critiques, and paper orders."
  def topic(fleet_id), do: "keyfleet:trading:#{fleet_id}"

  @fork_keys %{
    :symbol => :symbol,
    "symbol" => :symbol,
    :direction => :direction,
    "direction" => :direction,
    :horizon => :horizon,
    "horizon" => :horizon,
    :title => :title,
    "title" => :title,
    :thesis => :thesis,
    "thesis" => :thesis,
    :evidence_url => :evidence_url,
    "evidence_url" => :evidence_url,
    :notebook_commit_ref => :notebook_commit_ref,
    "notebook_commit_ref" => :notebook_commit_ref,
    :entry_price => :entry_price,
    "entry_price" => :entry_price,
    :diff_summary => :diff_summary,
    "diff_summary" => :diff_summary
  }

  @doc "Forks an existing `parent` Take into a linked child Take in the same fleet."
  def fork_take(%Take{} = parent, attrs, opts \\ []) when is_map(attrs) do
    overrides = normalize_fork_attrs(attrs)

    defaults = %{
      fleet_id: parent.fleet_id,
      parent_take_id: parent.id,
      symbol: parent.symbol,
      direction: parent.direction,
      horizon: parent.horizon,
      title: "Fork: #{parent.title}",
      thesis: parent.thesis,
      evidence_url: parent.evidence_url,
      notebook_commit_ref: parent.notebook_commit_ref,
      entry_price: parent.entry_price,
      diff_summary: "Forked from Take #{parent.id}"
    }

    open_take(Map.merge(defaults, overrides), opts)
  end

  defp normalize_fork_attrs(attrs) do
    Enum.reduce(attrs, %{}, fn {key, value}, acc ->
      case Map.fetch(@fork_keys, key) do
        {:ok, atom_key} when not is_nil(value) -> Map.put(acc, atom_key, value)
        _ -> acc
      end
    end)
  end

  @doc "Computes the simulated paper portfolio leaderboard per Key for `fleet_id`."
  def paper_leaderboard(fleet_id, mark_prices \\ %{}, opts \\ []) do
    case list_paper_orders(fleet_id, opts) do
      {:ok, orders} -> {:ok, PaperMath.rank_by_key(orders, mark_prices)}
      {:error, error} -> {:error, error}
    end
  end
end
