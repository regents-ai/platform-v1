defmodule RegentsWeb.AgentCapabilityController do
  @moduledoc "HTTP transport for the same Ash actions exposed on hosted MCP."
  use RegentsWeb, :controller

  alias RegentsWeb.AgentTools.{Account, Public}
  alias RegentsWeb.ClientAddress

  def action(conn, _options) do
    action = action_name(conn)
    resource = if action == :stake_summary, do: Public, else: Account
    context = %{patchbay_limit_key: ClientAddress.tag(conn)}
    actor = conn.assigns[:actor]

    result =
      if conn.query_string == "" and
           Enum.all?(conn.params, fn {_name, value} -> is_binary(value) end) do
        resource
        |> Ash.ActionInput.for_action(action, conn.params, actor: actor, context: context)
        |> Ash.run_action()
      else
        {:error, :invalid_fields}
      end

    answer(put_resp_header(conn, "cache-control", "no-store"), result)
  end

  defp answer(conn, {:ok, result}), do: json(conn, result)

  defp answer(conn, {:error, %Ash.Error.Forbidden{}}),
    do: refusal(conn, 403, "agent_not_paired", "A current pairing is required.")

  defp answer(conn, {:error, %Ash.Error.Invalid{errors: errors}}) do
    case Enum.find(errors, &is_struct(&1, Public.Refused)) do
      %{body: %{error: %{code: code}} = body} ->
        conn |> put_status(status(code)) |> json(body)

      _ ->
        refusal(conn, 422, "invalid_input", "Check the documented fields and current allowance.")
    end
  end

  defp answer(conn, {:error, :invalid_fields}),
    do: refusal(conn, 422, "invalid_input", "Use only the documented fields.")

  defp answer(conn, {:error, _}),
    do: refusal(conn, 503, "unavailable", "The requested reading is unavailable.")

  defp status("wallet_required"), do: 409
  defp status("profile_not_created"), do: 404
  defp status("rate_limited"), do: 429
  defp status("read_only"), do: 503
  defp status(_code), do: 422

  defp refusal(conn, status, code, message),
    do: conn |> put_status(status) |> json(%{error: %{code: code, message: message}})
end
