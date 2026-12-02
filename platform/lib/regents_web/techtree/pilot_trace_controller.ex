defmodule RegentsWeb.Techtree.PilotTraceController do
  @moduledoc "Downloads the run trace that Sean released to this order’s owner."
  use RegentsWeb, :controller

  alias Regents.Account.Actors.Human
  alias Regents.Techtree.Factory
  alias RegentsWeb.Techtree.Outage

  def show(%{assigns: %{current_human_account: nil}} = conn, %{"id" => id}),
    do: redirect(conn, to: ~p"/techtree/account/orders/#{id}")

  def show(conn, %{"id" => id}),
    do: download(conn, id, Human.for_account(conn.assigns.current_human_account))

  def paired(conn, %{"id" => id}), do: download(conn, id, conn.assigns.actor)

  defp download(conn, id, actor) do
    conn = put_resp_header(conn, "cache-control", "private, no-store")

    with {:ok, uuid} <- Ecto.UUID.cast(id),
         {:ok, {:ok, bytes}} when is_binary(bytes) <-
           Outage.read(fn -> Factory.get_released_trace(uuid, actor: actor) end) do
      conn
      |> put_resp_header("x-content-type-options", "nosniff")
      |> send_download({:binary, bytes},
        filename: "run-trace-#{uuid}.json",
        content_type: "application/json"
      )
    else
      :database_down -> send_resp(conn, 503, "Your order is unavailable. Please try again.")
      _ -> send_resp(conn, 404, "Trace unavailable.")
    end
  end
end
