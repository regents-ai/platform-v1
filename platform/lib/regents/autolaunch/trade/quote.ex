defmodule Regents.Autolaunch.Trade.Quote do
  @moduledoc """
  Live multi-venue on-chain swap quoting for Autolaunch Trade:

    * **Base (8453)** — queries the supported venue configurations in a single `Multicall3` call at
      the latest block: Uniswap V3 (0.01%, 0.05%, 0.30%, 1.00%), Aerodrome
      Slipstream CL (tick spacings 1, 10, 50, 100, 200), and Aerodrome V2 (volatile
      and stable), plus the Slipstream MetaDEX and Slipstream V3 deployments for
      tokenized stocks, then ranks every responding venue by exact output amount.
    * **Robinhood Chain (4663)** — quotes direct `USDG <-> STOCK` swaps on the
      stock's deployed `stock_route` contract, plus 2-hop `STOCK_A -> USDG ->
      STOCK_B` rotations so agents can rebalance directly across any of the 25
      live 24/7 tokenized stocks and ETFs.
  """

  alias RegentChain.Call
  alias Regents.Autolaunch.Chain.{Multicall, Rpc}
  alias Regents.Autolaunch.Earn.Amount
  alias Regents.Autolaunch.Trade.{Catalog, StockPool}

  @default_slippage_bps 50
  @max_slippage_bps 1000
  @uniswap_v3_fees [100, 500, 3000, 10_000]
  @aerodrome_cl_spacings [1, 10, 50, 100, 200]
  # Metaquoter substitutes TickMath.MIN_SQRT_RATIO + 1 / MAX_SQRT_RATIO - 1 when
  # sqrtPriceLimitX96 == 0. A swap whose post-price reaches either directional extreme
  # stopped early without consuming all of amountIn and must not be published.
  @min_sqrt_ratio_limit 4_295_128_740
  @max_sqrt_ratio_limit 1_461_446_703_485_210_103_287_273_052_203_988_822_378_723_970_341

  @type venue_quote :: %{
          venue_id: String.t(),
          protocol: String.t(),
          label: String.t(),
          kind: atom(),
          router: String.t(),
          amount_out: pos_integer(),
          formatted_out: String.t(),
          gas_estimate: non_neg_integer() | nil,
          bps_vs_best: integer(),
          params: map()
        }

  @type result :: %{
          chain: Catalog.chain(),
          lab: map(),
          rpc_opts: keyword(),
          block: Rpc.block(),
          sell: Catalog.asset(),
          buy: Catalog.asset(),
          amount_in: pos_integer(),
          formatted_in: String.t(),
          slippage_bps: pos_integer(),
          best: venue_quote(),
          min_amount_out: non_neg_integer(),
          formatted_min_out: String.t(),
          quotes: [venue_quote()],
          execution_price: String.t(),
          inverse_price: String.t()
        }

  @doc """
  Quotes swapping `amount` (human decimal string, e.g. `"100"` or `"0.5"`) of
  `sell` into `buy` on `chain` at the latest block.
  """
  @spec quote(map()) :: {:ok, result()} | {:error, atom()}
  def quote(params) when is_map(params) do
    with {:ok, chain} <- Catalog.normalize_chain(params[:chain]),
         {:ok, sell} <- Catalog.find_asset(chain, params[:sell]),
         {:ok, buy} <- Catalog.find_asset(chain, params[:buy]),
         :ok <- ensure_distinct(sell, buy),
         {:ok, amount_in} <- parse_amount(params[:amount], sell.decimals),
         {:ok, slippage_bps} <- parse_slippage(params[:slippage_bps]),
         {:ok, lab} <- Catalog.lab(chain),
         opts = Catalog.rpc_opts(chain, lab),
         {:ok, block} <- Rpc.latest_block(opts),
         {:ok, quotes} <- fetch_quotes(chain, sell, buy, amount_in, block, opts) do
      {:ok,
       build_result(%{
         chain: chain,
         lab: lab,
         rpc_opts: opts,
         block: block,
         sell: sell,
         buy: buy,
         amount_in: amount_in,
         slippage_bps: slippage_bps,
         quotes: quotes
       })}
    end
  end

  defp ensure_distinct(%{address: addr}, %{address: addr}), do: {:error, :same_asset}
  defp ensure_distinct(_sell, _buy), do: :ok

  defp parse_amount(amount, decimals) when is_binary(amount) do
    case Amount.entry(amount, decimals) do
      {:valid, units} -> {:ok, units}
      _invalid -> {:error, :invalid_amount}
    end
  end

  defp parse_amount(_amount, _decimals), do: {:error, :invalid_amount}

  defp parse_slippage(nil), do: {:ok, @default_slippage_bps}

  defp parse_slippage(bps) when is_integer(bps) and bps >= 1 and bps <= @max_slippage_bps,
    do: {:ok, bps}

  defp parse_slippage(bps) when is_binary(bps) do
    case Integer.parse(String.trim(bps)) do
      {value, ""} -> parse_slippage(value)
      _invalid -> {:error, :invalid_slippage}
    end
  end

  defp parse_slippage(_bps), do: {:error, :invalid_slippage}

  # -- Base DEX Aggregation (one Multicall3 batch) -------------

  defp fetch_quotes(:base, sell, buy, amount_in, block, opts) do
    specs = base_venue_specs(sell, buy, amount_in)
    reads = Enum.map(specs, & &1.call)

    with {:ok, raw_answers} <- Multicall.read(reads, block, opts) do
      specs
      |> Enum.zip(raw_answers)
      |> Enum.flat_map(fn {spec, answer} -> decode_venue(spec, answer, buy.decimals) end)
      |> rank_quotes()
    end
  end

  # -- Robinhood 24/7 Stock Route (1-hop USDG <-> STOCK or 2-hop rotation) --

  defp fetch_quotes(:robinhood, sell, buy, amount_in, block, opts) do
    usdg = Catalog.usdg()

    cond do
      sell.address == usdg.address and is_binary(buy.route) ->
        quote_robinhood_direct(buy.route, sell, buy, amount_in, block, opts)

      buy.address == usdg.address and is_binary(sell.route) ->
        quote_robinhood_direct(sell.route, sell, buy, amount_in, block, opts)

      is_binary(sell.route) and is_binary(buy.route) ->
        quote_robinhood_two_hop(sell, buy, usdg, amount_in, block, opts)

      true ->
        {:error, :no_liquidity}
    end
  end

  defp quote_robinhood_direct(route, sell, buy, amount_in, block, opts) do
    data =
      Call.encode("quoteExactIn(address,address,uint256)", [sell.address, buy.address, amount_in])

    case Rpc.call_uint(route, data, block, opts) do
      {:ok, amount_out} when amount_out > 0 ->
        {:ok,
         [
           %{
             venue_id: "robinhood-stock-route",
             protocol: "Robinhood Stock Route",
             label: "Robinhood 24/7 Stock Route",
             kind: :robinhood_direct,
             router: route,
             amount_out: amount_out,
             formatted_out: Rpc.format_units(amount_out, buy.decimals),
             gas_estimate: nil,
             bps_vs_best: 0,
             params: %{hops: 1, route: route}
           }
         ]}

      {:ok, 0} ->
        {:error, :no_liquidity}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp quote_robinhood_two_hop(sell, buy, usdg, amount_in, block, opts) do
    hop1_data =
      Call.encode("quoteExactIn(address,address,uint256)", [sell.address, usdg.address, amount_in])

    with {:ok, usdg_out} when usdg_out > 0 <- Rpc.call_uint(sell.route, hop1_data, block, opts),
         hop2_data =
           Call.encode("quoteExactIn(address,address,uint256)", [
             usdg.address,
             buy.address,
             usdg_out
           ]),
         {:ok, final_out} when final_out > 0 <- Rpc.call_uint(buy.route, hop2_data, block, opts) do
      {:ok,
       [
         %{
           venue_id: "robinhood-stock-route-2hop",
           protocol: "Robinhood Stock Route",
           label: "Robinhood 24/7 Stock Route (via USDG)",
           kind: :robinhood_two_hop,
           router: sell.route,
           amount_out: final_out,
           formatted_out: Rpc.format_units(final_out, buy.decimals),
           gas_estimate: nil,
           bps_vs_best: 0,
           params: %{
             hops: 2,
             hop1_route: sell.route,
             hop2_route: buy.route,
             usdg_address: usdg.address,
             usdg_out: usdg_out,
             formatted_usdg_out: Rpc.format_units(usdg_out, usdg.decimals)
           }
         }
       ]}
    else
      {:ok, 0} -> {:error, :no_liquidity}
      {:error, reason} -> {:error, reason}
    end
  end

  defp base_venue_specs(sell, buy, amount_in) do
    routers = Catalog.base_routers()

    uni_specs(routers, sell, buy, amount_in) ++
      aero_cl_specs(routers, sell, buy, amount_in) ++
      aero_meta_specs(routers, sell, buy, amount_in) ++
      aero_v2_specs(routers, sell, buy, amount_in)
  end

  defp uni_specs(routers, sell, buy, amount_in) do
    Enum.map(@uniswap_v3_fees, fn fee ->
      data =
        Call.encode("quoteExactInputSingle((address,address,uint256,uint24,uint160))", [
          {sell.address, buy.address, amount_in, fee, 0}
        ])

      %{
        venue_id: "uniswap-v3-#{fee}",
        protocol: "Uniswap V3",
        label: "Uniswap V3 (#{fee_label(fee)})",
        kind: :uniswap_v3,
        router: routers.uniswap_v3_router,
        params: %{fee: fee},
        call: {routers.uniswap_v3_quoter, data}
      }
    end)
  end

  defp aero_cl_specs(routers, sell, buy, amount_in) do
    original =
      {routers.aerodrome_cl_quoter, routers.aerodrome_cl_router, "aerodrome-cl",
       @aerodrome_cl_spacings}

    stock =
      {routers.aerodrome_cl_v3_quoter, routers.aerodrome_cl_v3_router, "aerodrome-cl-v3", [1, 10]}

    deployments =
      if sell.category == "stock" or buy.category == "stock",
        do: [original, stock],
        else: [original]

    for {quoter, router, id, spacings} <- deployments, spacing <- spacings do
      data =
        Call.encode("quoteExactInputSingle((address,address,uint256,int24,uint160))", [
          {sell.address, buy.address, amount_in, spacing, 0}
        ])

      %{
        venue_id: "#{id}-#{spacing}",
        protocol: "Aerodrome Slipstream",
        label: "Aerodrome Slipstream (tick #{spacing})",
        kind: :aerodrome_cl,
        router: router,
        params: %{tick_spacing: spacing},
        call: {quoter, data}
      }
    end
  end

  defp aero_meta_specs(routers, sell, buy, amount_in) do
    if sell.category == "stock" or buy.category == "stock" do
      for spacing <- [1, 10],
          {:ok, pool} <- [StockPool.meta_address(sell.address, buy.address, spacing)] do
        data =
          Call.encode("quoteExactInputSingleV3(address,address,uint256,uint160)", [
            pool,
            sell.address,
            amount_in,
            0
          ])

        %{
          venue_id: "aerodrome-cl-meta-#{spacing}",
          protocol: "Aerodrome Slipstream",
          label: "Aerodrome Slipstream MetaDEX (tick #{spacing})",
          kind: :aerodrome_cl,
          quote_format: :metaquoter,
          router: routers.aerodrome_meta_router,
          params: %{tick_spacing: spacing},
          call: {routers.aerodrome_meta_quoter, data}
        }
      end
    else
      []
    end
  end

  defp aero_v2_specs(routers, sell, buy, amount_in) do
    for {stable, suffix, name} <- [{false, "volatile", "Volatile"}, {true, "stable", "Stable"}] do
      data =
        Call.encode("getAmountsOut(uint256,(address,address,bool,address)[])", [
          amount_in,
          [{sell.address, buy.address, stable, routers.aerodrome_v2_factory}]
        ])

      %{
        venue_id: "aerodrome-v2-#{suffix}",
        protocol: "Aerodrome V2",
        label: "Aerodrome V2 (#{name})",
        kind: :aerodrome_v2,
        router: routers.aerodrome_v2_router,
        params: %{stable: stable, factory: routers.aerodrome_v2_factory},
        call: {routers.aerodrome_v2_router, data}
      }
    end
  end

  defp decode_venue(_spec, :reverted, _decimals), do: []

  defp decode_venue(%{quote_format: :metaquoter} = spec, raw, decimals) do
    case raw do
      <<amount_out::256, sqrt_after::256, _ticks::256>>
      when amount_out > 0 and sqrt_after > @min_sqrt_ratio_limit and
             sqrt_after < @max_sqrt_ratio_limit ->
        [venue_entry(spec, amount_out, nil, decimals)]

      _other ->
        []
    end
  end

  defp decode_venue(%{kind: kind} = spec, raw, decimals)
       when kind in [:uniswap_v3, :aerodrome_cl] do
    case raw do
      <<amount_out::256, _sqrt::256, _ticks::256, gas::256>> when amount_out > 0 ->
        [venue_entry(spec, amount_out, gas, decimals)]

      _other ->
        []
    end
  end

  defp decode_venue(%{kind: :aerodrome_v2} = spec, raw, decimals) do
    case raw do
      <<32::256, 2::256, _in::256, amount_out::256>> when amount_out > 0 ->
        [venue_entry(spec, amount_out, nil, decimals)]

      _other ->
        []
    end
  end

  defp venue_entry(spec, amount_out, gas, decimals) do
    %{
      venue_id: spec.venue_id,
      protocol: spec.protocol,
      label: spec.label,
      kind: spec.kind,
      router: spec.router,
      amount_out: amount_out,
      formatted_out: Rpc.format_units(amount_out, decimals),
      gas_estimate: gas,
      bps_vs_best: 0,
      params: spec.params
    }
  end

  defp rank_quotes([]), do: {:error, :no_liquidity}

  defp rank_quotes(quotes) do
    sorted = Enum.sort_by(quotes, &{-&1.amount_out, &1.gas_estimate || 0})
    best_out = hd(sorted).amount_out

    ranked =
      Enum.map(sorted, fn entry ->
        bps = div((entry.amount_out - best_out) * 10_000, best_out)
        %{entry | bps_vs_best: bps}
      end)

    {:ok, ranked}
  end

  defp build_result(%{
         chain: chain,
         lab: lab,
         rpc_opts: opts,
         block: block,
         sell: sell,
         buy: buy,
         amount_in: amount_in,
         slippage_bps: slippage_bps,
         quotes: quotes
       }) do
    best = hd(quotes)
    min_out = div(best.amount_out * (10_000 - slippage_bps), 10_000)

    %{
      chain: chain,
      lab: lab,
      rpc_opts: opts,
      block: block,
      sell: sell,
      buy: buy,
      amount_in: amount_in,
      formatted_in: Rpc.format_units(amount_in, sell.decimals),
      slippage_bps: slippage_bps,
      best: best,
      min_amount_out: min_out,
      formatted_min_out: Rpc.format_units(min_out, buy.decimals),
      quotes: quotes,
      execution_price: ratio_string(best.amount_out, buy.decimals, amount_in, sell.decimals),
      inverse_price: ratio_string(amount_in, sell.decimals, best.amount_out, buy.decimals)
    }
  end

  defp ratio_string(num, num_dec, den, den_dec) when num > 0 and den > 0 do
    scale = 8
    numerator = num * Integer.pow(10, den_dec + scale)
    denominator = den * Integer.pow(10, num_dec)
    Rpc.format_units(div(numerator, denominator), scale)
  end

  defp fee_label(100), do: "0.01%"
  defp fee_label(500), do: "0.05%"
  defp fee_label(3000), do: "0.30%"
  defp fee_label(10_000), do: "1.00%"
end
