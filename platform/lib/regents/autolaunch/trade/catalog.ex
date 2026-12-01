defmodule Regents.Autolaunch.Trade.Catalog do
  @moduledoc """
  Supported chains, tradeable DeFi assets and tokenized stocks on Base (8453), and all 25
  live 24/7 tokenized stocks and ETFs on Robinhood Chain (4663) for single-player
  multi-venue swap aggregation (`Regents.Autolaunch.Trade`).
  """

  alias Regents.Autolaunch.Lab
  alias Regents.Autolaunch.Robinhood.Lab, as: RobinhoodLab

  @robinhood_path Application.app_dir(:regents, "priv/autolaunch/deployment/robinhood.json")
  @external_resource @robinhood_path

  @robinhood_manifest @robinhood_path |> File.read!() |> Jason.decode!()
  @usdg_address @robinhood_manifest |> get_in(["addresses", "usdg"]) |> String.downcase()

  @base_routers %{
    uniswap_v3_quoter: "0x3d4e44eb1374240ce5f1b871ab261cd16335b76a",
    uniswap_v3_router: "0x2626664c2603336e57b271c5c0b26f421741e481",
    aerodrome_cl_quoter: "0x254cf9e1e6e233aa1ac962cb9b05b2cfeaae15b0",
    aerodrome_cl_router: "0xbe6d8f0d05cc4be24d5167a3ef062215be6d18a5",
    aerodrome_cl_v3_quoter: "0x514c8b5f54112481e28028f1166bd78501089259",
    aerodrome_cl_v3_router: "0x698cb2b6dd822994581fea6ea4fc755d1363a92f",
    aerodrome_meta_quoter: "0x1ddfec5058180c207f55bb77d95acdd0d8227868",
    aerodrome_meta_router: "0x9ee35bf1bd69a03c6f0393582030fce8bb93d418",
    aerodrome_v2_router: "0xcf77a3ba9a5ca399b7c97c74d54e5b1beb874e43",
    aerodrome_v2_factory: "0x420dd381b31aef6683db6b902084cb0ffece40da"
  }

  @base_assets [
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "USDC",
      name: "USD Coin",
      address: "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913",
      decimals: 6,
      category: "stablecoin",
      route: nil
    },
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "WETH",
      name: "Wrapped Ether",
      address: "0x4200000000000000000000000000000000000006",
      decimals: 18,
      category: "crypto",
      route: nil
    },
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "cbBTC",
      name: "Coinbase Wrapped BTC",
      address: "0xcbb7c0000ab88b473b1f5afd9ef808440eed33bf",
      decimals: 8,
      category: "crypto",
      route: nil
    },
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "cbETH",
      name: "Coinbase Wrapped Staked ETH",
      address: "0x2ae3f1ec7f1f5012cfeab0185bfc7aa3cf0dec22",
      decimals: 18,
      category: "lst",
      route: nil
    },
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "wstETH",
      name: "Wrapped stETH",
      address: "0xc1cba3fcea344f92d9239c08c0568f6f2f0ee452",
      decimals: 18,
      category: "lst",
      route: nil
    },
    %{
      chain: :base,
      chain_id: 8453,
      symbol: "EURC",
      name: "Euro Coin",
      address: "0x60a3e35cc302bfa44cb288bc5a4f316fdb1adb42",
      decimals: 6,
      category: "stablecoin",
      route: nil
    }
  ]

  # Pool observations select quote candidates. Quote reads current liquidity at a
  # fresh block before publishing a price or preparing a swap.
  @stocks_path Application.app_dir(:regents, "priv/autolaunch/stocks/upcoming-2026-11-30.json")
  @external_resource @stocks_path
  @stock_rows @stocks_path |> File.read!() |> Jason.decode!() |> Map.fetch!("stocks")

  @routed_stocks for row <- @stock_rows,
                     pools = Regents.Autolaunch.Trade.StockPool.verified(row),
                     pools != [],
                     do: {row, pools}
  @stock_pools Map.new(Enum.flat_map(@routed_stocks, fn {_row, pools} -> pools end))

  @base_stocks (for {row, _pools} <- @routed_stocks do
                  %{
                    chain: :base,
                    chain_id: 8453,
                    symbol: row["symbol"],
                    name: row["name"],
                    address: String.downcase(row["token_address"]),
                    decimals: 8,
                    category: "stock",
                    route: nil
                  }
                end)

  @base_assets @base_assets ++ @base_stocks

  @usdg_asset %{
    chain: :robinhood,
    chain_id: 4663,
    symbol: "USDG",
    name: "Global Dollar",
    address: @usdg_address,
    decimals: 6,
    category: "stablecoin",
    route: nil
  }

  @robinhood_stocks (for stock <- Map.get(@robinhood_manifest, "stocks", []),
                         stock["launch_admission"] == "admitted" and is_binary(stock["route"]) do
                       %{
                         chain: :robinhood,
                         chain_id: 4663,
                         symbol: stock["symbol"],
                         name: stock["name"],
                         address: String.downcase(stock["address"]),
                         decimals: stock["decimals"] || 18,
                         category: "stock",
                         route: String.downcase(stock["route"])
                       }
                     end)

  @robinhood_assets [@usdg_asset | @robinhood_stocks]

  @stock_pairs for {%{"ticker" => ticker, "symbol" => base}, _pools} <-
                     @routed_stocks,
                   %{symbol: robinhood} <- @robinhood_stocks,
                   ticker == robinhood,
                   do: %{ticker: ticker, base_symbol: base, robinhood_symbol: robinhood}

  @stock_pairs Enum.sort_by(@stock_pairs, & &1.ticker)

  @doc "Base stocks with a verified pool and an admitted Robinhood counterpart, sorted by ticker."
  def stock_pairs, do: @stock_pairs

  @type chain :: :base | :robinhood

  @type asset :: %{
          chain: chain(),
          chain_id: pos_integer(),
          symbol: String.t(),
          name: String.t(),
          address: String.t(),
          decimals: pos_integer(),
          category: String.t(),
          route: String.t() | nil
        }

  @doc "Whether at least one trading chain deployment is configured on this site."
  @spec enabled?() :: boolean()
  def enabled?, do: Lab.configured?() or RobinhoodLab.configured?()

  @doc "Pinned Base DEX router and quoter addresses."
  @spec base_routers() :: map()
  def base_routers, do: @base_routers

  @doc "Add verified pool identity to a Base observation while preserving its date and quantities."
  def stock_pool(pool), do: Map.merge(pool, Map.get(@stock_pools, pool["identifier"], %{}))

  @doc "The Robinhood Chain USDG settlement asset."
  @spec usdg() :: asset()
  def usdg, do: @usdg_asset

  @doc "All chains active on this deployment."
  @spec active_chains() :: [chain()]
  def active_chains do
    chains = if Lab.configured?(), do: [:base], else: []
    if RobinhoodLab.configured?(), do: chains ++ [:robinhood], else: chains
  end

  @doc "Human display name for a chain key."
  @spec chain_name(chain()) :: String.t()
  def chain_name(:base), do: "Base"
  def chain_name(:robinhood), do: "Robinhood Chain"

  @doc "Chain metadata summary for API and MCP responses."
  @spec chain_info(chain()) :: map()
  def chain_info(:base) do
    %{
      id: "base",
      chain_id: 8453,
      name: "Base",
      venues: ["Uniswap V3", "Aerodrome Slipstream", "Aerodrome V2"],
      asset_count: length(@base_assets)
    }
  end

  def chain_info(:robinhood) do
    %{
      id: "robinhood",
      chain_id: 4663,
      name: "Robinhood Chain",
      venues: ["Robinhood 24/7 Stock Route"],
      asset_count: length(@robinhood_assets)
    }
  end

  @doc "Normalizes a chain selector string, atom, or chain id."
  @spec normalize_chain(term()) :: {:ok, chain()} | {:error, :unknown_chain}
  def normalize_chain(chain) when chain in [:base, "base", "Base", "8453", 8453], do: {:ok, :base}

  def normalize_chain(chain)
      when chain in [:robinhood, "robinhood", "Robinhood", "4663", 4663],
      do: {:ok, :robinhood}

  def normalize_chain(_other), do: {:error, :unknown_chain}

  @doc "Normalizes an optional chain filter (`all`, `base`, or `robinhood`)."
  @spec normalize_filter(term()) :: {:ok, :all | chain()} | {:error, :unknown_chain}
  def normalize_filter(value) when value in [nil, "", :all, "all"], do: {:ok, :all}
  def normalize_filter(value), do: normalize_chain(value)

  @doc "All configured assets on `chain` (or across active chains when `:all`)."
  @spec assets(:all | chain()) :: [asset()]
  def assets(:all), do: Enum.flat_map(active_chains(), &assets/1)
  def assets(:base), do: @base_assets
  def assets(:robinhood), do: @robinhood_assets

  @doc "Finds an asset on `chain` by symbol or lowercase/checksummed contract address."
  @spec find_asset(chain(), term()) :: {:ok, asset()} | {:error, :unknown_asset}
  def find_asset(chain, identifier) when is_binary(identifier) do
    target = identifier |> String.trim() |> String.downcase()

    chain
    |> assets()
    |> Enum.find(fn asset ->
      String.downcase(asset.symbol) == target or asset.address == target
    end)
    |> case do
      nil -> {:error, :unknown_asset}
      asset -> {:ok, asset}
    end
  end

  def find_asset(_chain, _identifier), do: {:error, :unknown_asset}

  @doc "Resolves the configured RPC lab for `chain`."
  @spec lab(chain()) :: {:ok, map()} | {:error, :chain_unavailable}
  def lab(:base) do
    case Lab.current() do
      {:ok, lab} -> {:ok, lab}
      {:error, _reason} -> {:error, :chain_unavailable}
    end
  end

  def lab(:robinhood) do
    case RobinhoodLab.current() do
      {:ok, lab} -> {:ok, lab}
      {:error, _reason} -> {:error, :chain_unavailable}
    end
  end

  @doc "RPC options for reading `chain` against `lab`."
  @spec rpc_opts(chain(), map()) :: keyword()
  def rpc_opts(:base, lab), do: Lab.rpc_opts(lab, "autolaunch trade")
  def rpc_opts(:robinhood, lab), do: RobinhoodLab.rpc_opts(lab)
end
