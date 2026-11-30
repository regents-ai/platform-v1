defmodule RegentsWeb.AgentContractsTest do
  use ExUnit.Case, async: false
  alias Mix.Tasks.Regents.VerifyContracts.AgentParity
  alias RegentsWeb.{Endpoint, PublicDocuments}

  @behaviour Siwa.AgentAuthPlug.Client
  @impl true
  def verify_http_request(_payload, _opts),
    do: {:error, %{source: :siwa_plug, reason: :missing_proof}}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:phoenix)

    unless Process.whereis(Regents.PubSub),
      do: start_supervised!({Phoenix.PubSub, name: Regents.PubSub})

    unless Process.whereis(Regents.RateLimiter), do: start_supervised!(Regents.RateLimiter)
    unless Process.whereis(Endpoint), do: start_supervised!({Endpoint, server: false})
    :ok
  end

  test "the skill index and each advertised skill match the actual response bytes" do
    index = PublicDocuments.agent_skills_index()
    assert [] == AgentParity.check_skills(index)
    [first | rest] = index["skills"]

    assert [_] =
             AgentParity.check_skills(%{
               "skills" => [Map.put(first, "digest", "sha256:incorrect") | rest]
             })

    assert [_] = AgentParity.check_skills(%{"skills" => rest})
  end

  test "an unsigned request to the paired brief exposes no account data" do
    conn =
      Plug.Test.conn(:get, "/api/agent/v1/return-brief")
      |> Plug.Conn.put_private(:paired_agent_proof, client: __MODULE__)
      |> Endpoint.call(Endpoint.init([]))

    assert conn.status in [401, 403]
    assert %{"error" => %{"code" => _}} = Jason.decode!(conn.resp_body)
    refute conn.resp_body =~ "next_actions"
    assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "operation parity detects moved routes, changed verbs and duplicate identifiers" do
    original = [{"getExample", "GET", "/example"}]
    assert AgentParity.compare_operations(original, original) == []

    for modified <- [
          [{"getExample", "GET", "/elsewhere"}],
          [{"getExample", "POST", "/example"}],
          original ++ original
        ] do
      refute AgentParity.compare_operations(original, modified) == []
    end
  end

  test "a mismatched wallet preparation command fails the cross-transport check" do
    %{"tools" => tools} = File.read!("priv/tool_manifest.json") |> Jason.decode!()
    %{"commands" => commands} = File.read!("../cli/regents/commands.json") |> Jason.decode!()
    assert AgentParity.check_tools(commands, tools) == []

    changed =
      Enum.map(commands, fn
        %{"webmcp" => "regents_stake_prepare_steps"} = command ->
          Map.put(command, "path", "/wrong")

        other ->
          other
      end)

    assert [failure] = AgentParity.check_tools(changed, tools)
    assert failure =~ "regents_stake_prepare_steps"
  end

  test "sitemap omits private workspaces and dates the public changelog" do
    xml = PublicDocuments.sitemap()
    refute xml =~ "/keyfleet/personal"
    assert xml =~ "/techtree/services/swarm-verify</loc>"
    assert xml =~ ~r"/changelog</loc><lastmod>\d{4}-\d{2}-\d{2}</lastmod>"
  end
end
