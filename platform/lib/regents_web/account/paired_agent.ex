defmodule RegentsWeb.Account.PairedAgent do
  @moduledoc "Verify SIWA once, admit only an agent paired with a person who has an account here, and check the pairing again before the answer is sent."
  @behaviour Plug
  import Plug.Conn
  alias RegentAgents.{Authority, Broker}
  alias Regents.Account.Actors.{Agent, Human}

  @not_paired_message "This agent has no current pairing."
  @not_paired_hint "Ask your person to sign in on this site and pair you with Pair New Agent on their Agents page, then send the request again. Help: https://regents.sh/patchbay/errors/agent_not_paired"

  def init(opts), do: opts

  def call(conn, opts) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    options =
      Keyword.merge(
        [client: Broker, hooks: RegentAgents.HTTP.Hooks, audience: Broker.audience()],
        conn.private[:paired_agent_proof] || []
      )

    conn |> Siwa.AgentAuthPlug.call(options) |> resolve_verified(opts)
  end

  defp resolve_verified(%{halted: true} = conn, _mode), do: conn

  defp resolve_verified(conn, mode) do
    with %{regent_agent: %RegentAgents.Agent{} = verified} <- conn.assigns,
         {:ok, credential_ref} <- credential_ref(conn) do
      resolve(conn, verified, credential_ref, mode)
    else
      %{regent_agent_refusal: refusal} ->
        refuse_proof(conn, refusal)

      _ ->
        refuse(
          conn,
          401,
          "authentication_required",
          "A signed agent request is required.",
          "Prepare and sign the exact request with your SIWA signer."
        )
    end
  end

  # The unified MCP router requests an identity without a pairing only for its
  # bootstrap handshake and signed identity tools. Every private action keeps
  # the ordinary pairing pipeline and its final response recheck.
  defp resolve(conn, verified, credential_ref, mode) do
    case verified |> agent(credential_ref) |> Agent.with_pairing() do
      {:ok, %Agent{pairing: %Human{}} = actor} ->
        conn
        |> assign(:actor, actor)
        |> recheck_before_response(actor)

      {:ok, %Agent{} = actor} when mode == :identity ->
        assign(conn, :actor, actor)

      {:ok, %Agent{pairing: :none}} ->
        refuse_pairing(conn, :agent_not_paired)

      {:ok, %Agent{pairing: :person_not_here}} ->
        refuse_pairing(conn, :person_not_here)

      {:error, _} ->
        refuse_pairing(conn, :agent_unavailable)
    end
  end

  # A product with its own proof hooks also keeps its refusal contract.
  defp refuse_pairing(%{private: %{paired_agent_proof: opts}} = conn, reason) do
    hooks = Keyword.fetch!(opts, :hooks)
    hooks.deny(conn, %{reason: reason, source: :paired_agent})
  end

  defp refuse_pairing(conn, :agent_not_paired),
    do: refuse(conn, 403, "agent_not_paired", @not_paired_message, @not_paired_hint)

  defp refuse_pairing(conn, :person_not_here),
    do:
      refuse(
        conn,
        403,
        "person_not_here",
        "The person this agent is paired with hasn't signed in on this site yet.",
        "Ask your person to sign in on this site once, then send the request again. Help: https://regents.sh/patchbay/errors/person_not_here"
      )

  defp refuse_pairing(conn, :agent_unavailable),
    do:
      refuse(
        conn,
        503,
        "unavailable",
        "The paired account could not be read.",
        "Try again in a moment with fresh proof."
      )

  # The verified request's credential, `sha256:` over its receipt and key id,
  # each sent exactly once. The SIWA plug refuses a repeat on this node; a
  # missing one is refused by the SIWA service, not here, so it is answered
  # here too.
  defp credential_ref(conn) do
    case {get_req_header(conn, Siwa.Contract.header_for("receipt")),
          get_req_header(conn, Siwa.Contract.header_for("key_id"))} do
      {[receipt], [key_id]} ->
        {:ok,
         "sha256:" <>
           Base.encode16(:crypto.hash(:sha256, [receipt, "\n", key_id]), case: :lower)}

      _missing ->
        :error
    end
  end

  # Build the actor only from the proof the SIWA service verified.
  defp agent(%RegentAgents.Agent{} = verified, credential_ref) do
    %Agent{
      wallet_address: verified.wallet,
      chain_id: verified.chain_id,
      verification_method: verification_method(verified.verification_method),
      receipt_expires_at: expiry(verified.receipt_expires_at),
      audience: Broker.audience(),
      credential_ref: credential_ref,
      registry_url: verified.registry_listing,
      human_id: verified.human_id,
      same_person_agent_count: verified.same_person_agent_count
    }
  end

  defp verification_method("eoa_recovery"), do: :eoa_recovery
  defp verification_method("erc1271"), do: :erc1271
  defp verification_method("erc6492"), do: :erc6492
  defp verification_method(_other), do: nil

  defp expiry(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, expires_at, _offset} -> expires_at
      _invalid -> nil
    end
  end

  defp expiry(_absent), do: nil

  @doc "Rechecks the same pairing episode before returning a private answer."
  def recheck_before_response(conn, %Agent{} = actor),
    do: recheck_before_response(conn, actor.wallet_address, actor.pairing_id, actor.privy_user_id)

  @doc "Rechecks a verified agent’s pairing when a product uses its own actor."
  def recheck_before_response(conn, wallet, pairing_id, owner),
    do: register_before_send(conn, &recheck(&1, wallet, pairing_id, owner))

  # The read ran after the pairing was resolved. Before anything is sent, the
  # wallet's current pairing must still be this request's episode and owner.
  defp recheck(conn, wallet, pairing_id, owner) do
    case Authority.resolve(Regents.Repo, wallet) do
      {:ok, %{id: ^pairing_id, privy_user_id: ^owner}} ->
        conn

      {:error, reason} when reason != :not_paired and conn.status not in 200..299 ->
        conn

      {:error, reason} when reason != :not_paired ->
        replace(
          conn,
          503,
          "unavailable",
          "The paired account could not be read.",
          "Try again in a moment with fresh proof."
        )

      _changed ->
        replace(conn, 403, "agent_not_paired", @not_paired_message, @not_paired_hint)
    end
  end

  # The refusal carries nothing of the answer it replaces: a download's file
  # name, built from the former owner's title, goes with its body.
  defp replace(conn, status, code, message, hint) do
    %{conn | status: status, resp_body: error_body(code, message, hint)}
    |> delete_resp_header("content-disposition")
    |> put_resp_content_type("application/json")
  end

  defp refuse_proof(conn, %{
         siwa_status: status,
         siwa_code: code,
         siwa_message: message,
         siwa_hint: hint
       })
       when status in 400..599,
       do: refuse(conn, status, code, message, hint)

  defp refuse_proof(conn, %{source: :siwa_plug, reason: reason}),
    do:
      refuse(
        conn,
        401,
        Atom.to_string(reason),
        "The signed request was refused.",
        "Sign the exact method, path and body without query parameters or duplicate proof headers."
      )

  defp refuse_proof(conn, %{reason: :siwa_request_failed}),
    do:
      refuse(
        conn,
        503,
        "siwa_request_failed",
        "The sign-in service could not be reached.",
        "Try again with fresh proof in a moment."
      )

  defp refuse_proof(conn, _),
    do:
      refuse(
        conn,
        401,
        "verification_failed",
        "The signed request could not be verified.",
        "Sign fresh proof with your SIWA signer for audience regents."
      )

  defp refuse(conn, status, code, message, hint) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, error_body(code, message, hint))
    |> halt()
  end

  defp error_body(code, message, hint),
    do: Jason.encode_to_iodata!(%{error: %{code: code, message: message, hint: hint}})
end
