defmodule RegentsWeb.Autolaunch.TradeAnswer do
  @moduledoc """
  Shared HTTP and hosted MCP response/refusal adapter for Autolaunch Trade.
  """

  alias Regents.Autolaunch.Trade.{Answer, Spreads, Strategy}
  alias RegentsWeb.Autolaunch.{ApiError, Refusal}

  @quote_keys ~w(chain sell buy amount slippage_bps)
  @prepare_keys ~w(chain sell buy amount slippage_bps signer)

  @doc "Lists supported chains and tradeable assets."
  def assets(chain_filter \\ "all") do
    wrap(Answer.assets(chain_filter))
  end

  @doc "Quotes a live swap across Base DEXs or Robinhood 24/7 stock routes."
  def quote(params) when is_map(params) do
    case parse_params(params, @quote_keys) do
      {:ok, parsed} -> wrap(Answer.quote(parsed))
      :error -> refusal(:invalid_request)
    end
  end

  @doc "Prepares unsigned ERC-8021 swap steps for `actor`'s verified wallet."
  def prepare(params, actor) when is_map(params) do
    case parse_params(params, @prepare_keys) do
      {:ok, parsed} -> wrap(Answer.prepare_for_actor(parsed, actor))
      :error -> refusal(:invalid_request)
    end
  end

  @doc "Sends a JSON answer or canonical API refusal on a Phoenix `conn`."
  def send(conn, {:ok, data}), do: ApiError.answer(conn, {:ok, %{data: data}})
  def send(conn, {:error, %Refusal{}} = error), do: ApiError.answer(conn, error)

  def spreads(params) when is_map(params) do
    params =
      Map.reject(params, fn {k, v} ->
        k in [:amount, "amount", :symbols, "symbols"] and is_nil(v)
      end)

    if Enum.all?(params, fn {_, v} -> is_binary(v) end),
      do: research_answer(Spreads.scan(params)),
      else: invalid_request()
  end

  def spreads(_params), do: invalid_request()

  def plan(params) when is_map(params) do
    if Enum.all?(params, &valid_plan_param?/1),
      do: research_answer(Strategy.plan(params)),
      else: invalid_request()
  end

  def plan(_params), do: invalid_request()

  # The planner validates names and goal-specific fields even when optional values are nil.
  defp valid_plan_param?({_key, nil}), do: true

  defp valid_plan_param?({key, value})
       when key in [:vault_apys, "vault_apys", :execution_quotes, "execution_quotes"],
       do: is_map(value) or is_binary(value)

  defp valid_plan_param?({key, value})
       when key in [
              :chain,
              "chain",
              :current_apy_bps,
              "current_apy_bps",
              :slippage_bps,
              "slippage_bps"
            ],
       do: is_binary(value) or is_integer(value)

  defp valid_plan_param?({_key, value}), do: is_binary(value)

  def invalid_request, do: research_answer({:error, :invalid_request})

  defp research_answer({:ok, data}), do: {:ok, data}

  defp research_answer({:error, reason}) do
    name = Atom.to_string(reason)
    message = name |> String.replace("_", " ") |> String.capitalize()
    {:error, Refusal.new(:unprocessable_entity, name, message <> ".")}
  end

  defp wrap({:ok, data}), do: {:ok, data}
  defp wrap({:error, reason}) when is_atom(reason), do: refusal(reason)

  defp refusal(reason) do
    {status, message} = Answer.refusal(reason)
    {:error, Refusal.new(status, Atom.to_string(reason), message)}
  end

  defp parse_params(params, allowed_keys) do
    string_map =
      Map.new(params, fn
        {k, v} when is_atom(k) -> {Atom.to_string(k), v}
        {k, v} -> {k, v}
      end)

    cleaned = Map.reject(string_map, fn {_k, v} -> is_nil(v) end)

    if Enum.all?(Map.keys(cleaned), &(&1 in allowed_keys)) and valid_types?(cleaned) do
      {:ok,
       %{
         chain: cleaned["chain"],
         sell: cleaned["sell"],
         buy: cleaned["buy"],
         amount: cleaned["amount"],
         slippage_bps: cleaned["slippage_bps"],
         signer: cleaned["signer"]
       }}
    else
      :error
    end
  end

  defp valid_types?(map) do
    Enum.all?(map, fn
      {"chain", v} -> is_binary(v) or is_atom(v) or is_integer(v)
      {"sell", v} -> is_binary(v)
      {"buy", v} -> is_binary(v)
      {"amount", v} -> is_binary(v)
      {"slippage_bps", v} -> is_integer(v) or is_binary(v)
      {"signer", v} -> is_binary(v)
      _other -> false
    end)
  end
end
