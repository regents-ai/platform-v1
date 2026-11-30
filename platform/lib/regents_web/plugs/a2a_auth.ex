defmodule RegentsWeb.Plugs.A2AAuth do
  @moduledoc """
  Authenticates callers to the A2A v1.0 endpoints (`/a2a/v1` and sub-routes).

  - Unauthenticated requests are admitted with an IP-scoped public caller
    (`authenticated?: false`, `actor: %{role: :public}`) so public A2A skills
    work out of the box while tasks stay isolated per caller.
  - Requests carrying SIWA headers are verified through
    `RegentsWeb.Account.PairedAgent`.
  - Requests carrying an `Authorization: Bearer ...` header are verified
    through `RegentOAuth` (upgraded to the paired `%Agent{}` when paired).
  - Malformed, expired, or ambiguous credentials are strictly refused (`401`)
    with an RFC 9728 `WWW-Authenticate` header pointing at
    `/.well-known/oauth-protected-resource/a2a/v1`.
  """

  @behaviour Plug

  import Plug.Conn

  alias Regents.Account.Actors.{Agent, ConnectedApp, Human}
  alias Regents.Account.Agents.HostedAddress
  alias RegentsWeb.Account.PairedAgent
  alias RegentsWeb.ClientAddress

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn = register_before_send(conn, &put_resp_header(&1, "cache-control", "private, no-store"))

    case {Siwa.AgentAuthPlug.signed_request?(conn), get_req_header(conn, "authorization")} do
      {true, [_ | _]} ->
        refuse(conn, 401, "ambiguous_credentials", "Send SIWA headers or Bearer token, not both.")

      {true, []} ->
        verify_siwa(conn)

      {false, [_ | _] = header} ->
        verify_bearer(conn, header)

      {false, []} ->
        owner_key = "anon:" <> anonymous_key(conn)

        assign(conn, :a2a_caller, %{
          actor: %{role: :public},
          task_actor: %{a2a_owner_key: owner_key},
          authenticated?: false,
          owner_key: owner_key
        })
    end
  end

  @doc "Builds the RFC 9728 `WWW-Authenticate` challenge header for `/a2a/v1`."
  @spec challenge_header() :: String.t()
  def challenge_header do
    if Regents.OAuth.enabled?() do
      metadata_url = RegentOAuth.issuer() <> "/.well-known/oauth-protected-resource/a2a/v1"
      scopes = Enum.join(RegentOAuth.scopes(), " ")
      ~s(Bearer resource_metadata="#{metadata_url}", scope="#{scopes}")
    else
      ~s(SIWA realm="regents")
    end
  end

  defp verify_siwa(conn) do
    conn = PairedAgent.call(conn, [])

    if conn.halted do
      conn
    else
      {actor, assigns} = Map.pop!(conn.assigns, :actor)
      owner_key = siwa_owner_key(actor)

      %{conn | assigns: assigns}
      |> assign(:a2a_caller, %{
        actor: actor,
        task_actor: %{a2a_owner_key: owner_key},
        authenticated?: true,
        owner_key: owner_key
      })
    end
  end

  defp verify_bearer(conn, header) do
    with true <- Regents.OAuth.enabled?(),
         ["Bearer " <> bearer] <- header,
         {:ok, principal} <-
           RegentOAuth.verify(bearer, RegentOAuth.resource(), RegentMCPAgents.identity_scope()) do
      actor = resolve_connected_actor(principal)
      owner_key = "acct:" <> principal.subject

      assign(conn, :a2a_caller, %{
        actor: actor,
        task_actor: %{a2a_owner_key: owner_key},
        authenticated?: true,
        owner_key: owner_key
      })
    else
      _invalid ->
        conn
        |> put_resp_header("www-authenticate", challenge_header())
        |> refuse(401, "unauthorized", "Valid Regents OAuth Bearer token or SIWA proof required.")
    end
  end

  defp resolve_connected_actor(%{subject: subject} = principal) do
    connected = %ConnectedApp{principal: principal}

    with true <- Regents.OAuth.agent_scope() in principal.scopes,
         {:ok, address} <- HostedAddress.read(principal),
         {:ok, %Agent{pairing: %Human{}, privy_user_id: ^subject} = agent} <-
           Agent.with_pairing(%Agent{
             wallet_address: address,
             chain_id: 8453,
             verification_method: :connected_app,
             audience: "regents",
             connection: principal
           }) do
      agent
    else
      _not_paired -> connected
    end
  end

  defp siwa_owner_key(%Agent{privy_user_id: subject}) when is_binary(subject),
    do: "acct:" <> subject

  defp siwa_owner_key(%Agent{wallet_address: wallet}) when is_binary(wallet),
    do: "wallet:" <> String.downcase(wallet)

  defp anonymous_key(conn), do: ClientAddress.tag(conn)

  defp refuse(conn, status, code, message) do
    conn
    |> put_status(status)
    |> Phoenix.Controller.json(%{error: %{code: code, message: message}})
    |> halt()
  end
end
