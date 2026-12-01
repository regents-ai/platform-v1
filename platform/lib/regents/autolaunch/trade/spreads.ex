defmodule Regents.Autolaunch.Trade.Spreads do
  @moduledoc """
  Compares the cost of buying the same equity with USDC and USDG at equal dollar
  notionals. Positive basis points mean Base is more expensive. Both quotes are
  ask prices. Independent inventory and a fresh sell quote on the other chain
  are required to execute the two trades.
  """

  alias Regents.Autolaunch.Earn.Amount
  alias Regents.Autolaunch.Trade.{Catalog, Quote}

  @freshness_seconds 120
  @chains [:base, :robinhood]
  @stable %{base: "USDC", robinhood: "USDG"}

  @doc "Verified Base stock pools with a matching admitted Robinhood 24/7 stock route."
  def pairs, do: Catalog.stock_pairs()

  @doc """
  Takes two buy quotes in smallest units. Each has amount_in, in_decimals,
  amount_out, decimals, and symbol. Optional Unix timestamps describe block
  times; a reader can flag an expired quote with stale: true.

  Returns the signed difference in prices over their midpoint, truncated toward
  zero in basis points. Direction uses the unrounded difference. For recurring
  decimals, the USD price strings show up to 18 fractional digits. The reduced
  USD-per-share fractions retain the full value.
  """
  @spec compute_spread(map(), map()) :: map() | {:error, atom()}
  def compute_spread(base, robinhood) do
    with :ok <- validate_leg(base),
         :ok <- validate_leg(robinhood),
         :ok <- compare_legs(base, robinhood) do
      {bn, bd} = price(base)
      {rn, rd} = price(robinhood)
      left = bn * rd
      right = rn * bd
      difference = left - right
      {cheaper, direction} = direction(difference)

      %{
        spread_bps: div(difference * 20_000, left + right),
        cheaper_chain: cheaper,
        direction: direction,
        base_price_usd: display_price(bn, bd),
        robinhood_price_usd: display_price(rn, rd),
        base_price_ratio: ratio(bn, bd),
        robinhood_price_ratio: ratio(rn, rd)
      }
    end
  end

  defp validate_leg(%{stale: true}), do: {:error, :stale_quote}

  defp validate_leg(%{timestamp: timestamp}) when not is_integer(timestamp) or timestamp < 0,
    do: {:error, :invalid_quote}

  defp validate_leg(%{
         amount_in: input,
         amount_out: out,
         in_decimals: di,
         decimals: decimals,
         symbol: symbol
       })
       when is_integer(input) and is_integer(out) and di in 0..255 and decimals in 0..255 and
              is_binary(symbol) and symbol != "" do
    if min(input, out) > 0, do: :ok, else: {:error, :nonpositive_quote}
  end

  defp validate_leg(_), do: {:error, :invalid_quote}

  defp compare_legs(a, b) do
    cond do
      String.replace_suffix(a.symbol, "c", "") != b.symbol ->
        {:error, :mismatched_symbols}

      a.amount_in * 10 ** b.in_decimals != b.amount_in * 10 ** a.in_decimals ->
        {:error, :unbalanced_notional}

      is_integer(a[:timestamp]) and is_integer(b[:timestamp]) and
          abs(a.timestamp - b.timestamp) > @freshness_seconds ->
        {:error, :stale_quote}

      true ->
        :ok
    end
  end

  defp price(leg) do
    n = leg.amount_in * 10 ** leg.decimals
    d = leg.amount_out * 10 ** leg.in_decimals
    gcd = Integer.gcd(n, d)
    {div(n, gcd), div(d, gcd)}
  end

  defp display_price(n, d), do: Amount.text(div(n * 10 ** 18, d), 18)
  defp ratio(n, d), do: %{numerator: Integer.to_string(n), denominator: Integer.to_string(d)}

  defp direction(delta) when delta > 0, do: {"robinhood", "buy_robinhood_sell_base"}
  defp direction(delta) when delta < 0, do: {"base", "buy_base_sell_robinhood"}
  defp direction(0), do: {"parity", "neutral"}

  @doc "Reads both chains concurrently for the selected tickers, or all pairs at $100 by default."
  def scan(params), do: scan(params, &Quote.quote/1, Regents.Autolaunch.TaskSupervisor)

  @doc false
  def scan(params, read, supervisor) when is_map(params) do
    with :ok <- validate_keys(params),
         {:ok, amount} <- notional(Map.get(params, :amount, Map.get(params, "amount", "100"))),
         {:ok, selected} <- select_pairs(Map.get(params, :symbols, Map.get(params, "symbols"))) do
      requests = for pair <- selected, chain <- @chains, do: {pair, chain}

      results =
        supervisor
        |> Task.Supervisor.async_stream_nolink(
          requests,
          fn {pair, chain} ->
            params = %{
              chain: chain,
              sell: @stable[chain],
              buy: symbol(pair, chain),
              amount: amount
            }

            read.(params)
          end,
          max_concurrency: 6,
          timeout: 25_000,
          on_timeout: :kill_task
        )
        |> Enum.zip(requests)
        |> Map.new(fn {outcome, {pair, chain}} -> {{pair.ticker, chain}, outcome} end)

      now = System.system_time(:second)
      {spreads, errors} = Enum.reduce(selected, {[], []}, &collect(&1, results, now, amount, &2))

      {:ok,
       %{
         amount: amount,
         basis: "equal_notional_buy_quotes",
         assumptions: [
           "USDC and USDG valued at one USD each",
           "One token represents comparable equity exposure on each chain"
         ],
         execution: %{
           tool: "autolaunch_trade_prepare",
           requires: [
             "Verify issuer terms, token addresses and share backing on both chains.",
             "Confirm independent cash and stock inventory on the respective chains.",
             "Quote the sell leg at the proposed size. Compare its minimum proceeds with the buy cost, gas and fees.",
             "Requote before preparing each unsigned leg. Check both block times and the owner's wallet."
           ]
         },
         spreads: Enum.sort_by(spreads, &{-abs(&1.spread_bps), &1.ticker}),
         errors: Enum.reverse(errors)
       }}
    end
  end

  def scan(_, _read, _supervisor), do: {:error, :invalid_request}

  defp validate_keys(params) do
    if Enum.all?(Map.keys(params), &(&1 in [:amount, "amount", :symbols, "symbols"])),
      do: :ok,
      else: {:error, :invalid_request}
  end

  defp notional(text) when is_binary(text) do
    case Amount.entry(text, 6) do
      {:valid, units} -> {:ok, Amount.text(units, 6)}
      _ -> {:error, :invalid_amount}
    end
  end

  defp notional(_), do: {:error, :invalid_amount}

  defp select_pairs(nil), do: {:ok, pairs()}
  defp select_pairs(text) when is_binary(text), do: select_pairs(String.split(text, ","))

  defp select_pairs(symbols) when is_list(symbols) and symbols != [] do
    if Enum.all?(symbols, &is_binary/1) do
      wanted = MapSet.new(symbols, &String.upcase(String.trim(&1)))

      selected =
        Enum.filter(pairs(), &(&1.ticker in wanted or String.upcase(&1.base_symbol) in wanted))

      known = MapSet.new(Enum.flat_map(selected, &[&1.ticker, String.upcase(&1.base_symbol)]))
      if MapSet.subset?(wanted, known), do: {:ok, selected}, else: {:error, :invalid_symbols}
    else
      {:error, :invalid_symbols}
    end
  end

  defp select_pairs(_), do: {:error, :invalid_symbols}

  defp collect(pair, results, now, amount, {spreads, errors}) do
    base = leg(results[{pair.ticker, :base}], now)
    rh = leg(results[{pair.ticker, :robinhood}], now)

    case {base, rh} do
      {{:ok, b}, {:ok, r}} ->
        case compute_spread(b, r) do
          {:error, reason} ->
            {spreads, [error(pair, :pair, reason) | errors]}

          spread ->
            row =
              pair
              |> Map.merge(spread)
              |> Map.merge(%{
                base_stock: b.asset,
                robinhood_stock: r.asset,
                base_block: b.block,
                robinhood_block: r.block,
                prepare: prepare(spread.cheaper_chain, pair, amount, b, r)
              })

            {[row | spreads], errors}
        end

      _ ->
        failed =
          for {chain, {:error, reason}} <- [base: base, robinhood: rh],
              do: error(pair, chain, reason)

        partial =
          for {chain, {:ok, leg}} <- [base: base, robinhood: rh], into: %{} do
            {chain,
             %{
               stock: leg.asset,
               shares: Amount.text(leg.amount_out, leg.decimals),
               block: leg.block
             }}
          end

        failed =
          if partial == %{},
            do: failed,
            else: Enum.map(failed, &Map.put(&1, :available_quote, partial))

        {spreads, Enum.reverse(failed, errors)}
    end
  end

  defp leg(
         {:ok,
          {:ok,
           %{
             block: %{timestamp: timestamp} = block,
             buy: %{symbol: symbol, decimals: decimals} = buy,
             sell: %{decimals: in_decimals},
             amount_in: input,
             best: %{amount_out: output}
           }}},
         now
       ) do
    leg = %{
      symbol: symbol,
      asset: Map.take(buy, [:symbol, :chain_id, :address, :decimals]),
      decimals: decimals,
      in_decimals: in_decimals,
      amount_in: input,
      amount_out: output,
      block: Map.take(block, [:hash, :number, :timestamp]),
      timestamp: timestamp
    }

    with :ok <- validate_leg(leg) do
      if timestamp in (now - @freshness_seconds)..(now + 15),
        do: {:ok, leg},
        else: {:error, :stale_quote}
    end
  end

  defp leg({:ok, {:ok, _malformed}}, _now), do: {:error, :invalid_quote}
  defp leg({:ok, {:error, reason}}, _) when is_atom(reason), do: {:error, reason}
  defp leg({:exit, :timeout}, _), do: {:error, :quote_timeout}
  defp leg(_, _), do: {:error, :quote_unavailable}

  defp error(pair, chain, reason),
    do: %{ticker: pair.ticker, chain: Atom.to_string(chain), reason: Atom.to_string(reason)}

  defp symbol(pair, :base), do: pair.base_symbol
  defp symbol(pair, :robinhood), do: pair.robinhood_symbol

  defp prepare("parity", _, _, _, _), do: nil

  defp prepare("base", pair, amount, b, r),
    do: prepare_legs(:base, :robinhood, pair, amount, b, r)

  defp prepare("robinhood", pair, amount, b, r),
    do: prepare_legs(:robinhood, :base, pair, amount, r, b)

  defp prepare_legs(buy, sell, pair, amount, acquired, other) do
    # Convert the acquired shares to whole smallest units on the selling chain.
    units = div(acquired.amount_out * 10 ** other.decimals, 10 ** acquired.decimals)
    shares = Amount.text(units, other.decimals)

    if match?({:valid, _}, Amount.entry(shares, other.decimals)) do
      %{
        buy: %{
          chain: Atom.to_string(buy),
          sell: @stable[buy],
          buy: symbol(pair, buy),
          amount: amount
        },
        sell: %{
          chain: Atom.to_string(sell),
          sell: symbol(pair, sell),
          buy: @stable[sell],
          amount: shares
        }
      }
    end
  end
end
