defmodule RegentsWeb.Plugs.McpConnectorRouter do
  @moduledoc """
  Runtime plug adapter forwarding a mounted connector path to `AshAi.Mcp.Router`
  using the scoped tool allowlist, instructions, and server name from
  `RegentsWeb.McpConnectors`.

  Resolving router options at request time avoids compile-time dependencies from
  `RegentsWeb.Router` to individual product Ash domains.
  """

  @behaviour Plug

  alias RegentsWeb.McpConnectors

  @impl true
  def init(opts), do: Keyword.fetch!(opts, :connector)

  @impl true
  def call(conn, connector) do
    router_opts =
      connector
      |> McpConnectors.router_opts()
      |> AshAi.Mcp.Router.init()

    AshAi.Mcp.Router.call(conn, router_opts)
  end
end
