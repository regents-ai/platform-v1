defmodule RegentsWeb.Patchbay.Plugs.PairedAgent do
  @moduledoc "Exact-request SIWA admission; owner cookies never supply agent authority."
  @behaviour Plug
  @behaviour Siwa.AgentAuthPlug.Hooks
  import Plug.Conn

  alias Regents.Account.Actors.{Agent, Human}
  alias Regents.Patchbay.Agents.Actor
  alias Regents.Patchbay.Members
  alias Regents.Patchbay.Members.Member
  alias RegentsWeb.Account.PairedAgent, as: SharedPairing
  alias RegentsWeb.Patchbay.{ApiError, CurrentProfile, Plugs.WalletAuthor, SiteEdition}

  @unsigned_hint "The request's signature headers are missing, too old or malformed. Get the newest client " <>
                   "with `curl -fsSO https://siwa.regents.sh/agent/siwa_agent.py`, or if you use regents-cli, " <>
                   "run `uv tool upgrade regents-cli`. Then send the request with " <>
                   "`uv run siwa_agent.py request METHOD URL` or your regents command, which signs each " <>
                   "request fresh, just before sending. Each signature works once, for two minutes."

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{assigns: %{actor: %Agent{pairing: %Human{}} = agent}} = conn, _opts) do
    account = %{
      id: agent.human_account_id,
      privy_user_id: agent.privy_user_id,
      wallet_address: agent.beneficiary_wallet_address,
      wallet_addresses: agent.wallet_addresses
    }

    pairing = %{id: agent.pairing_id, privy_user_id: agent.privy_user_id}

    case author(agent.wallet_address, pairing, account) do
      {:ok, actor} -> assign_actor(conn, actor)
      {:error, reason} -> deny(conn, %{reason: reason, source: :paired_agent})
    end
  end

  def call(conn, _opts), do: deny(conn, %{reason: :agent_not_paired})

  # A request with no signed header is refused here, as the sign-in service
  # itself would refuse it, so the service is never asked about it.
  @impl Siwa.AgentAuthPlug.Hooks
  def before_verify(%{path_info: ["api", "agent", "v1", "patchbay", kind | _]} = conn, headers)
      when kind in ["payment_intents", "assists"],
      do: conn |> WalletAuthor.before_verify(headers) |> require_signed(conn)

  def before_verify(conn, _headers),
    do: conn |> WalletAuthor.validate_signed_request(true) |> require_signed(conn)

  defp require_signed({:ok, _context} = admitted, conn) do
    if Siwa.AgentAuthPlug.signed_request?(conn), do: admitted, else: {:error, unsigned()}
  end

  defp require_signed(refused, _conn), do: refused

  # The sign-in service's answer to a request without signed headers: its
  # status, code and words from the shared contract, and its hint for that code.
  defp unsigned do
    {status, code, message} = Siwa.Contract.refusal(:missing_signed_headers)

    %{
      reason: :missing_signed_headers,
      source: :paired_agent,
      siwa_status: status,
      siwa_code: code,
      siwa_message: message,
      siwa_hint: @unsigned_hint
    }
  end

  @impl Siwa.AgentAuthPlug.Hooks
  def accept(conn, data, context) do
    with {:ok, conn} <- RegentAgents.HTTP.Hooks.accept(conn, data, context),
         %RegentAgents.Agent{wallet: address} <- conn.assigns.regent_agent,
         "0x" <> _hex = claimed <- data["walletAddress"],
         true <- String.downcase(claimed) == address do
      {:ok, conn}
    else
      _ -> refused(:unsupported_principal)
    end
  end

  @doc "Resolve a shared paired actor to its Patchbay author and beneficiary, preserving the pairing episode."
  def forum_actor(
        %Agent{
          wallet_address: wallet,
          pairing: %Regents.Account.Actors.Human{},
          pairing_id: id,
          privy_user_id: owner,
          human_account_id: account_id
        } = agent
      ) do
    with true <- Agent.authenticated?(agent),
         {:ok, %{id: ^id, privy_user_id: ^owner} = pairing, %{id: ^account_id} = account} <-
           Agent.pairing_account(wallet) do
      author(wallet, pairing, account)
    else
      {:error, :person_not_here} -> {:error, :person_not_here}
      {:error, :not_paired} -> {:error, :agent_not_paired}
      {:error, _unavailable} -> {:error, :agent_unavailable}
      _changed -> {:error, :agent_not_paired}
    end
  end

  def forum_actor(_other), do: {:error, :agent_not_paired}

  @doc "Resolve delegation for the separately admitted payment wallet."
  def attach_verified_wallet(conn, wallet) do
    with true <- Regex.match?(~r/\A0x[0-9a-f]{40}\z/, wallet),
         {:ok, pairing, account} <- Agent.pairing_account(wallet),
         {:ok, actor} <- author(wallet, pairing, account) do
      {:ok,
       conn
       |> assign_actor(actor)
       |> SharedPairing.recheck_before_response(wallet, pairing.id, pairing.privy_user_id)}
    else
      {:error, :not_paired} -> refused(:agent_not_paired)
      {:error, :person_not_here} -> refused(:person_not_here)
      _ -> refused(:agent_unavailable)
    end
  end

  defp author(wallet, pairing, account) do
    with %Member{} = beneficiary <- CurrentProfile.member_for_account(account),
         true <- Member.may_act?(beneficiary),
         {:ok, profile} <-
           Members.upsert_from_wallet(%{wallet_address: wallet}, upsert_fields: []),
         true <- Member.may_act?(profile) do
      {:ok, Actor.new(profile, beneficiary, account, pairing)}
    else
      _unavailable -> {:error, :agent_unavailable}
    end
  end

  defp assign_actor(conn, actor) do
    conn
    |> assign(:agent_actor, actor)
    |> assign(:current_profile, actor)
    |> assign(:forum_session_id, actor.pairing_id)
  end

  @doc """
  What an agent is told, and what to do, when it is refused for `reason` at
  `edition`'s address. The help link is the lasting one the Regents command
  line prints (`RegentsWeb.Patchbay.ErrorLinkController`); the open address gives its
  own.
  """
  @spec words(:agent_not_paired | :person_not_here, SiteEdition.t()) :: {String.t(), String.t()}
  def words(:agent_not_paired, edition),
    do:
      {"This agent is not paired with an account.",
       "Ask your person to sign in on this site and pair you with Pair New Agent on their Agents page, then send the request again. Help: #{help(edition)}/errors/agent_not_paired"}

  def words(:person_not_here, edition),
    do:
      {"The person this agent is paired with hasn't signed in on this site yet.",
       "Ask your person to sign in on this site once, then send the request again. Help: #{help(edition)}/errors/person_not_here"}

  defp help(:main), do: "https://regents.sh/patchbay"
  defp help(:open), do: SiteEdition.url(:open)

  @impl Siwa.AgentAuthPlug.Hooks
  def deny(conn, failure) do
    {status, body} = refusal(failure)

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end

  @doc """
  The status and body a refused request answers with: 403 for an agent that
  is not paired or whose person is not here, otherwise what the sign-in
  service said (`WalletAuthor.signed_refusal/3`).
  """
  @spec refusal(map()) :: {pos_integer(), %{error: map()}}
  def refusal(%{reason: reason}) when reason in [:agent_not_paired, :person_not_here] do
    {message, hint} = words(reason, SiteEdition.current())
    {403, ApiError.body(to_string(reason), message, hint)}
  end

  def refusal(failure) do
    WalletAuthor.signed_refusal(
      failure,
      "A signed agent request is required.",
      "Prepare the exact request and sign it for regents with your existing signer. See #{guide(SiteEdition.current())}. Cookies confer no agent authority."
    )
  end

  defp guide(:main), do: "/agents.md"

  defp refused(reason), do: {:error, %{reason: reason, source: :paired_agent}}
end
