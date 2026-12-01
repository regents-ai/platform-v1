defmodule RegentsWeb.AgentAccountAuthorizationTest do
  use ExUnit.Case, async: false
  import Plug.Conn
  import Plug.Test

  alias Regents.Account.Accounts.LinkedIdentity
  alias Regents.Account.Actors.{Agent, ConnectedApp}
  alias Regents.Account.Names.{Allowance, Claim}
  alias RegentsWeb.Account.ProfileOwner
  alias RegentsWeb.AgentTools.{Account, Portfolio, Public}
  alias RegentsWeb.Plugs.McpAgent

  @agent %Agent{
    wallet_address: "0x00000000000000000000000000000000000000aa",
    audience: "regents",
    verification_method: :eoa_recovery,
    chain_id: 8453
  }

  test "identity tools require a verified Base SIWA signature" do
    for action <- [:whoami, :pair] do
      assert Ash.can?({Account, action}, @agent)

      for actor <- [
            %{@agent | verification_method: nil},
            %{@agent | verification_method: :unknown},
            %{@agent | chain_id: 1},
            %{@agent | verification_method: :connected_app},
            %{@agent | audience: "other"}
          ] do
        refute Ash.can?({Account, action}, actor)
      end
    end
  end

  test "a full HTTP pairing budget refuses the MCP pair call before authentication or storage" do
    {:ok, _} = Application.ensure_all_started(:phoenix)
    unless Process.whereis(Regents.RateLimiter), do: start_supervised!(Regents.RateLimiter)

    unless Process.whereis(Regents.PubSub),
      do: start_supervised!({Phoenix.PubSub, name: Regents.PubSub})

    unless Process.whereis(RegentsWeb.Endpoint),
      do: start_supervised!({RegentsWeb.Endpoint, server: false})

    rpc = %{"method" => "tools/call", "params" => %{"name" => "regents_agent_pair"}}

    request =
      %{conn(:post, "/mcp", rpc) | remote_ip: {192, 0, 2, 78}}
      |> put_req_header("content-type", "application/json")

    for _ <- 1..10 do
      refute McpAgent.limit_pair(request).halted
    end

    refused = McpAgent.call(request, :unified)
    assert refused.halted and refused.status == 429
    assert [policy] = get_resp_header(refused, "ratelimit-policy")
    assert policy =~ ~s("pair";q=10;w=60)
    assert [_] = get_resp_header(refused, "retry-after")
  end

  test "connected applications and unpaired agents cannot act on private portfolio data" do
    for actor <- [%ConnectedApp{principal: %{subject: "test"}}, @agent],
        action <- [:profile, :name_check, :name_claim_free, :name_allowance, :account_connections] do
      refute Ash.can?({Account, action}, actor)
    end

    for actor <- [%ConnectedApp{principal: %{subject: "test"}}, @agent] do
      refute Ash.can?({Claim, :holding_label, %{label: "test"}}, actor)
      refute Ash.can?({Claim, :claim_free, %{label: "test"}}, actor)
      refute Ash.can?({Allowance, :mine}, actor)
      refute Ash.can?({%Allowance{address: @agent.wallet_address}, :use_free_claim}, actor)
      refute Ash.can?({LinkedIdentity, :read_mine}, actor)
    end
  end

  test "the availability read selects only existence evidence" do
    query = Ash.Query.for_read(Claim, :holding_label, %{label: "valid-name"}, actor: @agent)
    assert query.valid?
    assert query.select == [:id]
    assert query.limit == 1
  end

  test "portfolio errors expose stable codes, HTTP statuses and recovery instructions" do
    for {reason, code, status} <- [
          {Ash.Error.Changes.InvalidArgument.exception(
             field: :label,
             message: "is already claimed"
           ), "label_taken", 409},
          {Ash.Error.Changes.InvalidArgument.exception(
             field: :label,
             message: "Use lowercase letters."
           ), "invalid_label", 422},
          {Ash.Error.Changes.InvalidChanges.exception(message: "no free claims are left"),
           "no_free_claims", 422},
          {Ash.Error.Changes.InvalidChanges.exception(message: "active pairing required"),
           "agent_not_paired", 403}
        ] do
      assert {:error,
              %Public.Refused{status: ^status, body: %{error: %{code: ^code, hint: hint}}}} =
               Public.Refused.from_domain(Ash.Error.to_error_class(reason))

      assert is_binary(hint) and byte_size(hint) > 0
    end

    assert {:error, %Public.Refused{status: 503, body: %{error: %{code: "unavailable"}}}} =
             Public.Refused.from_domain(:rpc_failed)

    assert {:error, %Public.Refused{status: 422, body: %{error: %{code: "invalid_label"}}}} =
             Portfolio.name_check("INVALID", @agent)
  end

  defmodule TransactionRepo do
    @moduledoc false
    def in_transaction?, do: true
  end

  test "the transaction pairing change returns a structured refusal for a missing episode" do
    {failed, _} =
      Ash.Changeset.new(Claim)
      |> RegentAgents.RequirePairing.change([repo: TransactionRepo], %{actor: @agent})
      |> Ash.Changeset.run_before_actions()

    refute failed.valid?

    assert {:error, %Public.Refused{status: 403, body: %{error: %{code: "agent_not_paired"}}}} =
             Public.Refused.from_domain(Ash.Error.to_error_class(failed))
  end

  test "the hosted MCP dispatcher preserves pairing refusal envelopes" do
    args = %{"code" => "test", "name" => "Agent", "harness" => "other"}

    assert %{"code" => "harness_unknown"} =
             mcp_error("regents_agent_pair", %{args | "harness" => ""})

    assert %{"code" => "invalid_name"} = mcp_error("regents_agent_pair", %{args | "name" => " "})
    assert %{"code" => "pairing_failed"} = mcp_error("regents_agent_pair", %{args | "code" => ""})

    previous = Application.fetch_env!(:regents, :read_only)

    try do
      Application.put_env(:regents, :read_only, true)
      assert %{"code" => "read_only"} = mcp_error("regents_agent_pair", args)
    after
      Application.put_env(:regents, :read_only, previous)
    end
  end

  defp mcp_error(name, input) do
    request =
      conn(:post, "/mcp", "")
      |> put_req_header("mcp-protocol-version", "2025-11-25")
      |> Ash.PlugHelpers.set_actor(@agent)

    body = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "tools/call",
      "params" => %{"name" => name, "arguments" => %{"input" => input}}
    }

    response =
      AshAi.Mcp.Server.handle_post(
        request,
        body,
        nil,
        RegentsWeb.McpConnectors.router_opts(:unified)
      )

    assert %{"result" => %{"isError" => true, "content" => [%{"text" => json}]}} =
             Jason.decode!(response.resp_body)

    assert %{"error" => %{"message" => message, "hint" => hint} = error} = Jason.decode!(json)
    assert message != "" and hint != ""
    error
  end

  test "profile reads fail closed for an incomplete owner or missing Privy configuration" do
    assert is_nil(ProfileOwner.identity(%{privy_user_id: ""}))
    assert is_nil(ProfileOwner.identity(%{privy_user_id: nil}))
    previous = Application.fetch_env(:regents, :privy)

    try do
      Application.delete_env(:regents, :privy)

      assert {:error, %Public.Refused{status: 503, body: %{error: %{code: "unavailable"}}}} =
               Portfolio.profile(%{@agent | privy_user_id: "account"})
    after
      if match?({:ok, _}, previous), do: Application.put_env(:regents, :privy, elem(previous, 1))
    end
  end
end
