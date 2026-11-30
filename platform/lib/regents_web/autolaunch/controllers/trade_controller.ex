defmodule RegentsWeb.Autolaunch.TradeController do
  @moduledoc """
  Public HTTP endpoints for Autolaunch Trade: supported Base & Robinhood assets
  and live multi-venue on-chain swap quotes.
  """

  use RegentsWeb, :controller

  alias RegentsWeb.Autolaunch.{ApiError, Refusal, TradeAnswer}

  def assets(conn, params) do
    extra = Map.drop(params, ["chain"])

    if extra == %{} do
      TradeAnswer.send(conn, TradeAnswer.assets(params["chain"]))
    else
      ApiError.answer(
        conn,
        {:error, Refusal.new(:unprocessable_entity, "invalid_request", "Only chain is accepted.")}
      )
    end
  end

  def spreads(conn, params), do: TradeAnswer.send(conn, TradeAnswer.spreads(params))

  def plan(conn, params), do: TradeAnswer.send(conn, TradeAnswer.plan(params))

  def quote(conn, params) do
    TradeAnswer.send(conn, TradeAnswer.quote(params))
  end
end
