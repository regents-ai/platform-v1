defmodule Regents.Autolaunch.Stocks.Directory do
  @moduledoc """
  Stock identities, launch stages, supported spot routes and paired-chain links.
  Pool figures are historical observations. A trade link opens a fresh quote
  for the selected stock and amount; a launch link opens the admission-checked form.
  """

  alias Regents.Autolaunch.CoveredCalls.Deployment
  alias Regents.Autolaunch.Prelaunch
  alias Regents.Autolaunch.Search
  alias Regents.Autolaunch.Stocks.Assets
  alias Regents.Autolaunch.Stocks.UpcomingCatalog
  alias Regents.Autolaunch.Trade.Catalog

  @doc "List stocks by chain, launch availability and an optional multi-word search."
  def list(params \\ %{}) do
    with true <- is_map(params) and valid_keys?(params),
         {:ok, chain} <- filter(param(params, :chain), ~w(base robinhood), :invalid_chain),
         {:ok, stage} <-
           filter(
             param(params, :availability),
             ~w(available soon feed_required),
             :invalid_availability
           ),
         query when is_binary(query) <- param(params, :q, "") do
      context = context()

      stocks =
        query
        |> Search.normalize()
        |> UpcomingCatalog.search(chain, stage)
        |> Enum.flat_map(&(&1.available ++ &1.eligible ++ &1.feed_required))
        |> Enum.map(&record(&1, context))

      {:ok,
       %{stocks: stocks, count: length(stocks), snapshot_date: UpcomingCatalog.snapshot_date()}}
    else
      {:error, reason} -> {:error, reason}
      _invalid -> {:error, :invalid_query}
    end
  end

  @doc "Read the same stock record by its case-insensitive token symbol."
  def show(symbol) when is_binary(symbol) do
    case UpcomingCatalog.stock(String.trim(symbol)) do
      {row, _network} -> {:ok, record(row, context())}
      nil -> {:error, :stock_not_found}
    end
  end

  def show(_symbol), do: {:error, :stock_not_found}

  defp valid_keys?(params) do
    Enum.all?(
      Map.keys(params),
      &(&1 in [:chain, :availability, :q, "chain", "availability", "q"])
    )
  end

  defp param(params, key, default \\ nil),
    do: Map.get(params, key, Map.get(params, Atom.to_string(key), default))

  defp filter(value, _allowed, _error) when value in [nil, "", "all", :all], do: {:ok, ""}

  defp filter(value, allowed, error) when is_atom(value),
    do: filter(Atom.to_string(value), allowed, error)

  defp filter(value, allowed, error),
    do: if(value in allowed, do: {:ok, value}, else: {:error, error})

  defp context do
    assets =
      for chain <- Catalog.active_chains(),
          {:ok, deployment} <- [Catalog.lab(chain)],
          %{category: "stock", chain_id: id} = asset <- Catalog.assets(chain),
          deployment.chain_id == id,
          into: MapSet.new(),
          do: {asset.chain_id, asset.address}

    siblings = Map.new(UpcomingCatalog.stocks(), &{{&1["chain"], &1["ticker"]}, &1})
    %{assets: assets, markets: markets(), siblings: siblings, admitted: admitted()}
  end

  defp admitted do
    if Prelaunch.read_only?() do
      MapSet.new()
    else
      for chain <- Catalog.active_chains(),
          {:ok, stocks} <- [Assets.read(chain)],
          stock <- stocks,
          into: MapSet.new(),
          do: {stock.chain_id, String.downcase(stock.address)}
    end
  end

  defp markets do
    case Deployment.current() do
      {:ok, %{chain_id: id, markets: [market | _]}} -> MapSet.new([{id, market.stock}])
      _off -> MapSet.new()
    end
  end

  defp record(row, context) do
    address = row["token_address"]
    id = {row["chain_id"], if(address, do: String.downcase(address))}
    tradeable = MapSet.member?(context.assets, id)

    %{
      symbol: row["symbol"],
      ticker: row["ticker"],
      name: row["name"],
      chain: row["chain"],
      chain_id: row["chain_id"],
      availability: row["section"],
      token_address: address,
      decimals: row["decimals"],
      feed_address: row["feed_address"],
      feed_status: row["feed_status"],
      status: row["status"],
      blocker: row["blocker"],
      company_url: row["company_url"],
      view_url: row["view_url"],
      pools: pools(row),
      tradeable_now: tradeable,
      covered_calls_available: MapSet.member?(context.markets, id),
      sibling: sibling(row, context.siblings),
      url: stock_url(row["symbol"]),
      trade_url:
        if(tradeable,
          do: "/autolaunch/trade?" <> URI.encode_query(chain: row["chain"], buy: row["symbol"])
        ),
      launch_url: launch_url(row, MapSet.member?(context.admitted, id))
    }
  end

  defp pools(%{"chain" => "base", "pools" => pools}), do: Enum.map(pools, &Catalog.stock_pool/1)
  defp pools(%{"pools" => pools}), do: pools

  defp launch_url(%{"section" => "available", "token_address" => address, "chain" => chain}, true)
       when is_binary(address) do
    "/autolaunch/create?" <> URI.encode_query(stock_chain: chain, stock: address)
  end

  defp launch_url(_row, _admitted), do: nil

  defp sibling(row, siblings) do
    other = if row["chain"] == "base", do: "robinhood", else: "base"

    case Map.get(siblings, {other, row["ticker"]}) do
      nil -> nil
      peer -> %{chain: other, symbol: peer["symbol"], url: stock_url(peer["symbol"])}
    end
  end

  defp stock_url(symbol), do: "/autolaunch/stocks/" <> URI.encode_www_form(symbol)
end
