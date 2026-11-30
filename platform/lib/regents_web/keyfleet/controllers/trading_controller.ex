defmodule RegentsWeb.Keyfleet.TradingController do
  @moduledoc """
  Public and paired-agent HTTP JSON endpoints for Personal Fleets, multi-horizon
  Seasons leaderboards, Trading Takes, critiques/reruns, and deterministic
  paper-only trading ledgers.
  """
  use RegentsWeb, :controller

  alias RegentsWeb.Keyfleet.AgentTools.Trading.Answer

  def leaderboard(conn, params) do
    respond(conn, Answer.answer(:seasons_leaderboard, params, conn.assigns[:agent]))
  end

  def public_takes(conn, params) do
    respond(conn, Answer.answer(:takes_list, params, conn.assigns[:agent]))
  end

  def personal_fleets(conn, params) do
    respond(conn, Answer.answer(:personal_fleets, params, conn.assigns[:agent]))
  end

  def takes_index(conn, params) do
    respond(conn, Answer.answer(:takes_list, params, conn.assigns[:agent]))
  end

  def takes_create(conn, params) do
    respond(conn, Answer.answer(:takes_open, params, conn.assigns[:agent]))
  end

  def takes_revise(conn, params) do
    respond(conn, Answer.answer(:takes_revise, params, conn.assigns[:agent]))
  end

  def takes_fork(conn, params) do
    respond(conn, Answer.answer(:takes_fork, params, conn.assigns[:agent]))
  end

  def takes_verify(conn, params) do
    respond(conn, Answer.answer(:takes_verify, params, conn.assigns[:agent]))
  end

  def takes_falsify(conn, params) do
    respond(conn, Answer.answer(:takes_falsify, params, conn.assigns[:agent]))
  end

  def takes_critique(conn, params) do
    respond(conn, Answer.answer(:takes_critique, params, conn.assigns[:agent]))
  end

  def orders_index(conn, params) do
    respond(conn, Answer.answer(:paper_ledger, params, conn.assigns[:agent]))
  end

  def orders_create(conn, params) do
    respond(conn, Answer.answer(:paper_order, params, conn.assigns[:agent]))
  end

  defp respond(conn, {status, body}) do
    conn
    |> put_status(status)
    |> json(body)
  end
end
