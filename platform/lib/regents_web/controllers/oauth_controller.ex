defmodule RegentsWeb.OAuthController do
  @moduledoc """
  Connected-app OAuth sign-in (`Regents.OAuth`): Boruta's protocol routes, and
  consent under the verified browser session and CSRF. Refused on the read-only
  venue by `RegentsWeb.Plugs.ReadOnly`. While the connector is off, protocol
  and metadata routes answer 404 and consent pages are refused.
  """
  use RegentsWeb, :controller

  alias RegentsWeb.McpConnectors

  plug :rate_limit when action in [:register, :token, :revoke, :authorize, :approve]

  for action <- [:resource_metadata, :server_metadata, :register, :token, :revoke] do
    def unquote(action)(conn, _params), do: RegentOAuth.Protocol.call(conn, unquote(action))
  end

  @doc """
  RFC 9728 protected resource metadata for product-scoped MCP connectors
  (`/.well-known/oauth-protected-resource/mcp/:connector`), the ChatGPT
  Patchbay connector, and the A2A v1.0 endpoint.
  """
  def scoped_resource_metadata(conn, %{"connector" => slug}) do
    case McpConnectors.fetch_by_slug(slug) do
      {:ok, _spec} -> RegentOAuth.Protocol.call(conn, :resource_metadata)
      :error -> RegentOAuth.Protocol.json(conn, 404, %{error: "not_found"})
    end
  end

  def scoped_resource_metadata(conn, _params),
    do: RegentOAuth.Protocol.call(conn, :resource_metadata)

  for action <- [:authorize, :approve, :connections, :revoke_connection] do
    def unquote(action)(conn, _params), do: apply(RegentOAuth.Consent, unquote(action), [conn])
  end

  defp rate_limit(conn, _opts) do
    address = RegentsWeb.ClientAddress.key(conn)
    action = action_name(conn)
    limit = if action == :register, do: 30, else: 120

    case Regents.RateLimiter.admit({:oauth, action, address}, limit, 60) do
      {:ok, _} ->
        conn

      {:error, :rate_limited, _} ->
        conn
        |> put_resp_header("retry-after", "60")
        |> RegentOAuth.Protocol.json(429, %{error: "rate_limited"})
        |> halt()
    end
  end
end
