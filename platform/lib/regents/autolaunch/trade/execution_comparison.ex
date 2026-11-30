defmodule Regents.Autolaunch.Trade.ExecutionComparison do
  @moduledoc """
  Compares two issuer-specific buy quotes at the same notional. The caller's
  as_of clock makes freshness checks reproducible. Wallet review requires a
  new live quote regardless of the result.
  """

  alias Regents.Autolaunch.Earn.Amount
  alias Regents.Autolaunch.Trade.Catalog

  @chains ["base", "robinhood"]
  @quote_fields ~w(symbol amount min_shares gas_usd timestamp funded)

  @doc "Orders eligible venues by total USD cost per guaranteed share using exact integer ratios."
  def compare(nil, _pair, _notional),
    do: {:ok, %{selected: nil, decision: "compare_live", venues: []}}

  def compare(json, pair, notional) when is_binary(json) and byte_size(json) <= 8192 do
    case Jason.decode(json) do
      {:ok, %{} = data} -> compare(data, pair, notional)
      _ -> {:error, :invalid_execution_quotes}
    end
  end

  def compare(%{"as_of" => now} = data, pair, notional) when is_integer(now) and now > 0 do
    with true <- Enum.all?(Map.keys(data), &(&1 in ["as_of" | @chains])),
         {:ok, base} <- venue(:base, pair.base_symbol, data["base"], notional, now),
         {:ok, rh} <- venue(:robinhood, pair.robinhood_symbol, data["robinhood"], notional, now) do
      {decision, winner} = choose(base, rh)

      {:ok,
       %{
         as_of: now,
         decision: decision,
         selected: winner,
         venues: Enum.map([base, rh], &Map.drop(&1, [:cost, :shares, :scale]))
       }}
    else
      _ -> {:error, :invalid_execution_quotes}
    end
  end

  def compare(_bad, _pair, _notional), do: {:error, :invalid_execution_quotes}

  defp venue(chain, symbol, nil, _notional, _now),
    do: {:ok, %{chain: Atom.to_string(chain), symbol: symbol, status: "missing"}}

  defp venue(
         chain,
         symbol,
         %{"symbol" => symbol, "timestamp" => at, "funded" => funded} = quote,
         notional,
         now
       )
       when is_integer(at) and at > 0 and is_boolean(funded) do
    with true <- Enum.all?(Map.keys(quote), &(&1 in @quote_fields)),
         {:ok, asset} <- Catalog.find_asset(chain, symbol),
         {:valid, ^notional} <- units(quote["amount"], 6),
         {:valid, shares} <- units(quote["min_shares"], asset.decimals),
         {:ok, gas} <- gas_units(quote["gas_usd"]) do
      cost = notional + gas
      scale = 10 ** asset.decimals
      price = div(cost * scale * 10 ** 12, shares)

      {:ok,
       %{
         chain: Atom.to_string(chain),
         symbol: symbol,
         timestamp: at,
         status: eligibility(at, now, funded),
         estimated_gas_usd: Amount.text(gas, 6),
         min_shares: Amount.text(shares, asset.decimals),
         total_cost_usd: Amount.text(cost, 6),
         usd_per_min_share: Amount.text(price, 18),
         cost: cost,
         shares: shares,
         scale: scale
       }}
    else
      _ -> {:error, :invalid_execution_quotes}
    end
  end

  defp venue(_chain, _symbol, _quote, _notional, _now), do: {:error, :invalid_execution_quotes}

  defp eligibility(at, now, _funded) when at > now or now - at > 120, do: "stale"
  defp eligibility(_at, _now, false), do: "unfunded"
  defp eligibility(_at, _now, true), do: "eligible"

  defp choose(%{status: "eligible"} = a, %{status: "eligible"} = b) do
    left = a.cost * a.scale * b.shares
    right = b.cost * b.scale * a.shares

    cond do
      left < right -> {"lower_total_cost", a.chain}
      right < left -> {"lower_total_cost", b.chain}
      true -> {"parity", nil}
    end
  end

  defp choose(%{status: "eligible", chain: chain}, _), do: {"only_eligible_venue", chain}
  defp choose(_, %{status: "eligible", chain: chain}), do: {"only_eligible_venue", chain}
  defp choose(_, _), do: {"no_eligible_venue", nil}

  defp units(text, decimals) when is_binary(text) and byte_size(text) <= 100,
    do: Amount.entry(text, decimals)

  defp units(_text, _decimals), do: :invalid

  defp gas_units(text) do
    case units(text, 6) do
      {:valid, units} -> {:ok, units}
      {:invalid, :zero} -> {:ok, 0}
      _ -> :invalid
    end
  end
end
