defmodule RegentsWeb.Keyfleet.InfluencerController do
  @moduledoc """
  HTTP JSON endpoints for Base (`8453`) Keyfleet v2 Influencer Fleets:
  directory/factory metadata, live bonding-curve state, exact micro-USDC
  buy/sell quotes, anti-spoofing on-chain registration, and deterministic
  unsigned Base (`8453`) transaction calldata preparation.
  """
  use RegentsWeb, :controller

  alias RegentsWeb.Account.PairedAgent
  alias RegentsWeb.Keyfleet.AgentTools.Influencer.Answer

  def index(conn, params) do
    respond(conn, Answer.answer(:fleets_list, params, conn.assigns[:actor]))
  end

  def show(conn, params) do
    conn = maybe_verify_signed_agent(conn)

    if conn.halted do
      conn
    else
      respond(conn, Answer.answer(:fleet_show, params, conn.assigns[:actor]))
    end
  end

  def quote(conn, params) do
    respond(conn, Answer.answer(:quote, params, conn.assigns[:actor]))
  end

  def register(conn, params) do
    conn = maybe_verify_signed_agent(conn)

    if conn.halted do
      conn
    else
      respond(conn, Answer.answer(:register, params, conn.assigns[:actor]))
    end
  end

  def prepare_tx(conn, params) do
    conn = maybe_verify_signed_agent(conn)

    if conn.halted do
      conn
    else
      respond(conn, Answer.answer(:prepare_tx, params, conn.assigns[:actor]))
    end
  end

  # When a caller signs the request with SIWA headers, verify the paired agent
  # so `claimant_wallets` and default wallet/recipient resolution are backed by
  # cryptographic proof rather than client-supplied headers. Unsigned callers
  # remain anonymous (`actor: nil`, `claimant_wallets: []`).
  defp maybe_verify_signed_agent(conn) do
    if Siwa.AgentAuthPlug.signed_request?(conn) do
      PairedAgent.call(conn, [])
    else
      conn
    end
  end

  defp respond(conn, {status, body}) do
    conn
    |> put_status(status)
    |> json(body)
  end
end
