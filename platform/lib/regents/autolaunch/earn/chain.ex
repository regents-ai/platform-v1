defmodule Regents.Autolaunch.Earn.Chain do
  @moduledoc """
  Block-pinned on-chain reads for multi-protocol Earn markets across Base and
  Robinhood Chain:

    * `:aave_v3` — Aave V3 `IPool` reserves (`getReserveData`,
      `getReserveNormalizedIncome`, `getVirtualUnderlyingBalance`, aToken totals
      and wallet balances).
    * `:erc4626` — Standard ERC-4626 vaults (Morpho MetaMorpho V1/V2 on Base and
      Robinhood Chain, Spark Savings `sUSDC`): reads `asset`, `totalAssets`,
      `totalSupply`, `maxDeposit`, `convertToAssets`, wallet shares, `maxWithdraw`,
      and underlying wallet balance/allowance at one block, plus live APY from
      on-chain share-price growth (falling back to Morpho's public API on pruned
      non-archive RPCs).
    * `:compound_v3` — Compound III `Comet` markets on Base: reads `baseToken`,
      `totalSupply`, `getUtilization`, `getSupplyRate`, pause flags, available
      underlying liquidity, and wallet balance/allowance at one block.
  """

  alias RegentChain.Call
  alias Regents.Autolaunch.Chain.{Multicall, Rpc}
  alias Regents.Autolaunch.Earn.{Catalog, States}

  @ray 10 ** 27
  @seconds_per_year 31_536_000
  @max_uint256 2 ** 256 - 1
  @probe_address "0x0000000000000000000000000000000000000001"
  @morpho_api "https://api.morpho.org/graphql"
  @morpho_apy_ttl_ms 60_000

  @type terms :: %{
          block: Rpc.block(),
          a_token: String.t(),
          status: States.status(),
          rate: non_neg_integer(),
          supplied: non_neg_integer(),
          available: non_neg_integer(),
          cap: non_neg_integer(),
          capacity: States.capacity()
        }

  @type holding :: %{
          required(:wallet) => String.t(),
          required(:balance) => non_neg_integer(),
          required(:position) => States.position(),
          required(:usdc) => non_neg_integer(),
          required(:allowance) => non_neg_integer(),
          optional(:shares) => non_neg_integer()
        }

  @doc "The latest block on `lab`, with the options every read at it takes."
  def latest(product, lab) do
    opts = Catalog.rpc_opts(product, lab)
    with {:ok, block} <- Rpc.latest_block(opts), do: {:ok, block, opts}
  end

  @doc "Backwards-compatible 1-arity Base latest block helper."
  def latest(lab) do
    opts = Catalog.rpc_opts(%{chain_id: 8453}, lab)
    with {:ok, block} <- Rpc.latest_block(opts), do: {:ok, block, opts}
  end

  @doc """
  `product`'s market at the latest block on `lab`, and what `wallet` holds in
  it at the same block (`nil` for no wallet).
  """
  @spec read(map(), map(), String.t() | nil) ::
          {:ok, terms(), holding() | nil} | {:error, atom()}
  def read(product, lab, wallet) do
    case Catalog.kind(product) do
      :aave_v3 -> read_aave_v3(product, lab, wallet)
      :erc4626 -> read_erc4626(product, lab, wallet)
      :compound_v3 -> read_compound_v3(product, lab, wallet)
    end
  end

  # -- Aave V3 adapter ------------------------------------------------------

  defp read_aave_v3(product, lab, wallet) do
    with {:ok, block, opts} <- latest(product, lab),
         {:ok, reserve, index, available} <- reserve(product, block, opts),
         {:ok, [supplied, scaled | held]} <-
           amounts(totals(reserve) ++ aave_holdings(product, reserve, wallet), block, opts) do
      capacity =
        States.capacity(%{
          cap: reserve.cap,
          decimals: product.decimals,
          scaled: scaled + reserve.accrued_to_treasury,
          index: index
        })

      terms = %{
        block: block,
        a_token: reserve.a_token,
        status: States.status(reserve),
        rate: reserve.rate,
        supplied: supplied,
        available: available,
        cap: reserve.cap,
        capacity: capacity
      }

      {:ok, terms, aave_holding(wallet, held)}
    end
  end

  defp reserve(product, block, opts) do
    reads =
      for signature <- ~w|getReserveData(address) getReserveNormalizedIncome(address)
                          getVirtualUnderlyingBalance(address)|,
          do: {product.pool, Call.encode(signature, [product.asset_address])}

    with {:ok, [reserve, index, available]} <- Multicall.read(reads, block, opts),
         {:ok, words} <- words(reserve, 15),
         {:ok, reserve} <- asset(decode(words), product),
         {:ok, [index]} <- words(index, 1),
         {:ok, [available]} <- words(available, 1) do
      {:ok, reserve, index, available}
    end
  end

  defp asset(%{decimals: decimals} = reserve, %{decimals: decimals}), do: {:ok, reserve}
  defp asset(_reserve, _product), do: {:error, :invalid_chain_response}

  @doc """
  The Aave V3 reserve's fifteen words: configuration flags, decimals and supply
  cap, liquidity rate, market token, and treasury share.
  """
  @spec decode([non_neg_integer()]) :: map()
  def decode([config, _index, rate, _, _, _, _, _, a_token, _, _, _, accrued, _, _]) do
    %{
      decimals: bits(config, 48, 8),
      active: bits(config, 56, 1) == 1,
      frozen: bits(config, 57, 1) == 1,
      paused: bits(config, 60, 1) == 1,
      cap: bits(config, 116, 36),
      rate: rate,
      a_token: address(a_token),
      accrued_to_treasury: accrued
    }
  end

  defp bits(word, from, count), do: word |> Bitwise.bsr(from) |> Bitwise.band(2 ** count - 1)

  defp totals(reserve) do
    [
      {reserve.a_token, Call.encode("totalSupply()", [])},
      {reserve.a_token, Call.encode("scaledTotalSupply()", [])}
    ]
  end

  defp aave_holdings(_product, _reserve, nil), do: []

  defp aave_holdings(product, reserve, wallet) do
    [
      {reserve.a_token, Call.encode("balanceOf(address)", [wallet])},
      {product.asset_address, Call.encode("balanceOf(address)", [wallet])},
      {product.asset_address, Call.encode("allowance(address,address)", [wallet, product.pool])}
    ]
  end

  defp aave_holding(nil, []), do: nil

  defp aave_holding(wallet, [balance, usdc, allowance]),
    do: %{
      wallet: wallet,
      balance: balance,
      position: States.position(balance),
      usdc: usdc,
      allowance: allowance
    }

  # -- ERC-4626 adapter (Morpho V1/V2 & Spark on Base and Robinhood Chain) --

  defp read_erc4626(product, lab, wallet) do
    probe = wallet || @probe_address
    one_share = Integer.pow(10, 18)

    base_reads = [
      {product.pool, Call.encode("asset()", [])},
      {product.pool, Call.encode("totalAssets()", [])},
      {product.pool, Call.encode("maxDeposit(address)", [probe])},
      {product.pool, Call.encode("convertToAssets(uint256)", [one_share])}
    ]

    wallet_reads = erc4626_wallet_reads(product, wallet)

    with {:ok, block, opts} <- latest(product, lab),
         {:ok, [asset_word, total_assets, max_dep, share_assets | wallet_words]} <-
           amounts(base_reads ++ wallet_reads, block, opts),
         :ok <- verify_address(asset_word, product.asset_address),
         {:ok, holding, available} <-
           erc4626_holding_and_liquidity(product, wallet, wallet_words, total_assets, block, opts) do
      rate = erc4626_rate_ray(product, share_assets, block, opts)
      status = if max_dep == 0 and total_assets == 0, do: :paused, else: :open

      terms = %{
        block: block,
        a_token: product.pool,
        status: status,
        rate: rate,
        supplied: total_assets,
        available: available,
        cap: 0,
        capacity: erc4626_capacity(max_dep)
      }

      {:ok, terms, holding}
    end
  end

  defp erc4626_wallet_reads(_product, nil), do: []

  defp erc4626_wallet_reads(product, wallet) do
    [
      {product.pool, Call.encode("balanceOf(address)", [wallet])},
      {product.pool, Call.encode("maxWithdraw(address)", [wallet])},
      {product.asset_address, Call.encode("balanceOf(address)", [wallet])},
      {product.asset_address, Call.encode("allowance(address,address)", [wallet, product.pool])}
    ]
  end

  defp erc4626_holding_and_liquidity(_product, nil, [], total_assets, _block, _opts),
    do: {:ok, nil, total_assets}

  defp erc4626_holding_and_liquidity(
         product,
         wallet,
         [shares, max_withdraw, asset_bal, allowance],
         total_assets,
         block,
         opts
       ) do
    with {:ok, balance} <- convert_shares(product, shares, block, opts) do
      available = if shares > 0, do: max_withdraw, else: total_assets

      holding = %{
        wallet: wallet,
        balance: balance,
        shares: shares,
        position: States.position(balance),
        usdc: asset_bal,
        allowance: allowance
      }

      {:ok, holding, available}
    end
  end

  defp convert_shares(_product, 0, _block, _opts), do: {:ok, 0}

  defp convert_shares(product, shares, block, opts) do
    Rpc.call_uint(
      product.pool,
      Call.encode("convertToAssets(uint256)", [shares]),
      block,
      opts
    )
  end

  defp erc4626_capacity(max_dep) when max_dep >= div(@max_uint256, 2), do: :uncapped
  defp erc4626_capacity(0), do: :full
  defp erc4626_capacity(left), do: {:left, left}

  defp erc4626_rate_ray(product, now_assets, block, opts) do
    case historical_share_rate_ray(product, now_assets, block, opts) do
      {:ok, ray} -> ray
      :unavailable -> morpho_api_rate_ray(product)
    end
  end

  defp historical_share_rate_ray(product, now_assets, block, opts) when now_assets > 0 do
    lookback = if product.chain_id == 4663, do: 200_000, else: 43_200
    past_number = max(block.number - lookback, 1)
    past_hex = "0x" <> Integer.to_string(past_number, 16)
    data = Call.encode("convertToAssets(uint256)", [Integer.pow(10, 18)])

    with {:ok, %{"timestamp" => "0x" <> ts_hex, "hash" => past_hash}} <-
           Rpc.request("eth_getBlockByNumber", [past_hex, false], opts),
         {past_ts, ""} <- Integer.parse(ts_hex, 16),
         dt when dt > 60 <- block.timestamp - past_ts,
         {:ok, past_assets} when past_assets > 0 <-
           Rpc.call_uint(product.pool, data, %{number: past_number, hash: past_hash}, opts) do
      if now_assets >= past_assets do
        diff = now_assets - past_assets
        {:ok, div(diff * @seconds_per_year * @ray, past_assets * dt)}
      else
        {:ok, 0}
      end
    else
      _pruned_or_error -> :unavailable
    end
  end

  defp historical_share_rate_ray(_product, _now_assets, _block, _opts), do: :unavailable

  defp morpho_api_rate_ray(%{protocol: "Morpho", pool: pool, chain_id: chain_id}) do
    cache_key = {:morpho_apy, chain_id, String.downcase(pool)}
    now_ms = System.monotonic_time(:millisecond)

    case :persistent_term.get(cache_key, nil) do
      {ray, expires_at} when expires_at > now_ms ->
        ray

      _stale ->
        ray = fetch_morpho_apy_ray(pool, chain_id)
        :persistent_term.put(cache_key, {ray, now_ms + @morpho_apy_ttl_ms})
        ray
    end
  end

  defp morpho_api_rate_ray(_product), do: 0

  defp fetch_morpho_apy_ray(pool, chain_id) do
    v2_query = """
    query($addr: String!, $chain: Int!) {
      vaultV2ByAddress(address: $addr, chainId: $chain) { netApy avgNetApy }
    }
    """

    v1_query = """
    query($addr: String!, $chain: Int!) {
      vaultByAddress(address: $addr, chainId: $chain) { state { netApy apy } }
    }
    """

    case query_morpho_apy(v2_query, pool, chain_id, [
           ["vaultV2ByAddress", "netApy"],
           ["vaultV2ByAddress", "avgNetApy"]
         ]) do
      ray when ray > 0 ->
        ray

      _zero ->
        query_morpho_apy(v1_query, pool, chain_id, [
          ["vaultByAddress", "state", "netApy"],
          ["vaultByAddress", "state", "apy"]
        ])
    end
  end

  defp query_morpho_apy(query, pool, chain_id, paths) do
    case Req.post(@morpho_api,
           json: %{query: query, variables: %{addr: pool, chain: chain_id}},
           receive_timeout: 4_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: %{"data" => data}}} when is_map(data) ->
        apy = Enum.find_value(paths, 0.0, &get_in(data, &1))
        if is_number(apy) and apy > 0, do: trunc(apy * @ray), else: 0

      _other ->
        0
    end
  rescue
    _error -> 0
  end

  # -- Compound III Comet adapter (Base) ------------------------------------

  defp read_compound_v3(product, lab, wallet) do
    base_reads = [
      {product.pool, Call.encode("baseToken()", [])},
      {product.pool, Call.encode("totalSupply()", [])},
      {product.pool, Call.encode("getUtilization()", [])},
      {product.pool, Call.encode("isSupplyPaused()", [])},
      {product.pool, Call.encode("isWithdrawPaused()", [])},
      {product.asset_address, Call.encode("balanceOf(address)", [product.pool])}
    ]

    wallet_reads = compound_wallet_reads(product, wallet)

    with {:ok, block, opts} <- latest(product, lab),
         {:ok,
          [base_tok, total_supply, utilization, supply_paused, withdraw_paused, avail | held]} <-
           amounts(base_reads ++ wallet_reads, block, opts),
         :ok <- verify_address(base_tok, product.asset_address),
         {:ok, rate_per_sec} <-
           Rpc.call_uint(
             product.pool,
             Call.encode("getSupplyRate(uint256)", [utilization]),
             block,
             opts
           ) do
      rate_ray = rate_per_sec * @seconds_per_year * Integer.pow(10, 9)

      status =
        cond do
          supply_paused != 0 and withdraw_paused != 0 -> :paused
          supply_paused != 0 -> :frozen
          true -> :open
        end

      terms = %{
        block: block,
        a_token: product.pool,
        status: status,
        rate: rate_ray,
        supplied: total_supply,
        available: avail,
        cap: 0,
        capacity: :uncapped
      }

      {:ok, terms, aave_holding(wallet, held)}
    end
  end

  defp compound_wallet_reads(_product, nil), do: []

  defp compound_wallet_reads(product, wallet) do
    [
      {product.pool, Call.encode("balanceOf(address)", [wallet])},
      {product.asset_address, Call.encode("balanceOf(address)", [wallet])},
      {product.asset_address, Call.encode("allowance(address,address)", [wallet, product.pool])}
    ]
  end

  # -- Shared decoding helpers ----------------------------------------------

  defp verify_address(word, expected) do
    if String.downcase(address(word)) == String.downcase(expected),
      do: :ok,
      else: {:error, :invalid_chain_response}
  end

  defp amounts(reads, block, opts) do
    with {:ok, answers} <- Multicall.read(reads, block, opts) do
      answers |> Enum.map(&words(&1, 1)) |> one_word_each()
    end
  end

  defp one_word_each(read) do
    case Enum.find(read, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(read, fn {:ok, [amount]} -> amount end)}
      error -> error
    end
  end

  defp words(answer, count) when is_binary(answer) and byte_size(answer) == count * 32,
    do: {:ok, for(<<word::256 <- answer>>, do: word)}

  defp words(:reverted, _count), do: {:error, :chain_unavailable}
  defp words(_answer, _count), do: {:error, :invalid_chain_response}

  defp address(word),
    do:
      "0x" <> (word |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(40, "0"))
end
