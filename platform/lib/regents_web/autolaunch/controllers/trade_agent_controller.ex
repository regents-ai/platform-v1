defmodule RegentsWeb.Autolaunch.TradeAgentController do
  @moduledoc """
  Signed paired-agent endpoint for preparing non-custodial ERC-8021 Builder Code
  swap steps on Base DEXs (Uniswap V3, Aerodrome) and Robinhood 24/7 stock routes.
  """

  use RegentsWeb, :controller

  alias RegentsWeb.Autolaunch.TradeAnswer

  def prepare(conn, _params) do
    TradeAnswer.send(conn, TradeAnswer.prepare(conn.body_params, conn.assigns.actor))
  end
end
