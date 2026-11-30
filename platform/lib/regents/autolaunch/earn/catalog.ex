defmodule Regents.Autolaunch.Earn.Catalog do
  @moduledoc """
  Multi-protocol, multi-chain Earn product catalog from `config :regents,
  :earn_products` across Base (Aave V3, Morpho ERC-4626, Spark Savings,
  Compound III Comet) and Robinhood Chain (Morpho ERC-4626 USDG vaults).

  Every market metric is read directly from the chain at the latest block
  (`Regents.Autolaunch.Earn.Chain`); Autolaunch never holds custody and charges
  nothing on deposits or withdrawals.
  """

  alias Regents.Autolaunch.Lab
  alias Regents.Autolaunch.Robinhood.Lab, as: RobinhoodLab

  @type adapter_kind :: :aave_v3 | :erc4626 | :compound_v3

  @type product :: %{
          required(:id) => String.t(),
          required(:chain_id) => pos_integer(),
          required(:protocol) => String.t(),
          required(:market) => String.t(),
          required(:asset) => String.t(),
          required(:decimals) => pos_integer(),
          required(:pool) => String.t(),
          required(:asset_address) => String.t(),
          optional(:kind) => adapter_kind()
        }

  @doc "Whether the site offers Earn."
  def enabled?, do: Application.get_env(:regents, :earn, :off) == :on

  @doc "Adapter kind for a product (`:aave_v3`, `:erc4626`, or `:compound_v3`)."
  @spec kind(product()) :: adapter_kind()
  def kind(product), do: Map.get(product, :kind, :aave_v3)

  @doc "Human network name for a product's chain."
  @spec chain_name(product()) :: String.t()
  def chain_name(%{chain_id: 4663}), do: "Robinhood Chain"
  def chain_name(%{chain_id: 8453}), do: "Base"

  def chain_name(%{chain_id: id}),
    do: if(RobinhoodLab.test_chain?(id), do: "Robinhood test network", else: "Base")

  @doc "Every product configured in the catalog, in declaration order."
  @spec products() :: [product()]
  def products, do: Application.fetch_env!(:regents, :earn_products)

  @doc "Every product whose target chain deployment is currently active on this site."
  @spec available_products() :: [product()]
  def available_products do
    Enum.filter(products(), &match?({:ok, _lab}, lab(&1)))
  end

  @doc "The product with `id`, matched exactly."
  @spec product(term()) :: {:ok, product()} | {:error, :unknown_product}
  def product(id) when is_binary(id) do
    case Enum.find(products(), &(&1.id == id)) do
      nil -> {:error, :unknown_product}
      product -> {:ok, product}
    end
  end

  def product(_id), do: {:error, :unknown_product}

  @doc """
  The chain deployment `product` is read on (Base or Robinhood Chain), or
  `:earn_unavailable` when Earn is off or that chain is not configured here.
  """
  @spec lab(product()) :: {:ok, map()} | {:error, :earn_unavailable}
  def lab(%{chain_id: 4663} = product) do
    with true <- enabled?(),
         {:ok, %{chain_id: chain_id} = lab} <- RobinhoodLab.current(),
         true <- chain_id == product.chain_id or RobinhoodLab.test_chain?(chain_id) do
      {:ok, lab}
    else
      _unavailable -> {:error, :earn_unavailable}
    end
  end

  def lab(product) do
    with true <- enabled?(),
         {:ok, %{chain_id: chain_id} = lab} <- Lab.current(),
         true <- chain_id == product.chain_id or Lab.test_chain?(chain_id) do
      {:ok, lab}
    else
      _unavailable -> {:error, :earn_unavailable}
    end
  end

  @doc "RPC options for reading `product` against `lab`."
  @spec rpc_opts(product(), map()) :: keyword()
  def rpc_opts(%{chain_id: 4663}, lab), do: RobinhoodLab.rpc_opts(lab)
  def rpc_opts(_product, lab), do: Lab.rpc_opts(lab, "autolaunch earn")

  @doc """
  The risks of lending through a product, in plain words, as the page and every
  agent answer give them.
  """
  @spec risks(product()) :: [String.t()]
  def risks(%{protocol: protocol, asset: asset} = product) do
    curator_note =
      if kind(product) == :erc4626 and protocol == "Morpho" do
        "This ERC-4626 vault allocates #{asset} across isolated Morpho markets selected by its curator; rate and available liquidity reflect underlying market utilization."
      else
        "The rate changes. It moves with how much #{asset} is borrowed, and it can fall."
      end

    [
      curator_note,
      "A withdrawal depends on how much #{asset} is available at that moment. When most of it is lent out, you may have to wait for borrowers to repay.",
      "#{protocol}'s contracts, or the assets borrowers pledge, could fail, and money could be lost.",
      "Autolaunch never holds your funds and charges nothing. Your wallet deals with #{protocol} directly."
    ]
  end
end
