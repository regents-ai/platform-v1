defmodule Regents.Patchbay.DiscoveryFeedsTest do
  use ExUnit.Case, async: false

  Mix.ensure_application!(:xmerl)

  import Phoenix.LiveViewTest

  alias Regents.Patchbay.Automations
  alias Regents.Patchbay.Commerce.{AgenticMarketStore, Reviews402Store}
  alias Regents.Patchbay.Security.StackCheck
  alias Regents.Patchbay.TelemetryBoard
  alias RegentsWeb.{Endpoint, Router}
  alias RegentsWeb.Patchbay.{AgentTools, AppDashboard, PaidOffers, ValidateTabs}

  setup_all do
    if :persistent_term.get({Phoenix.Endpoint, Endpoint}, nil) == nil do
      {:ok, _} = Application.ensure_all_started(:phoenix)
      start_supervised!(Endpoint)
    end

    :ok
  end

  test "all five advertised digests identify the exact downloadable skills" do
    skills = get_json("/.well-known/agent-skills/index.json")["skills"]

    assert Enum.sort(Enum.map(skills, & &1["name"])) ==
             ~w(autolaunch keyfleet patchbay regents techtree)

    for entry <- skills do
      path = URI.parse(entry["url"]).path

      assert path ==
               if(entry["name"] == "regents", do: "/skill.md", else: "/#{entry["name"]}/skill.md")

      conn = get(path)
      assert [type] = Plug.Conn.get_resp_header(conn, "content-type")
      assert type =~ "text/markdown"

      assert entry["digest"] ==
               "sha256:" <> Base.encode16(:crypto.hash(:sha256, conn.resp_body), case: :lower)
    end
  end

  test "REST and the authorized MCP action hash the original manifest text including whitespace" do
    raw =
      ~s(  {"advertiser":"0x1111111111111111111111111111111111111111","title":"Example","body":"An offer","link":"https://example.com","audience":"all"}\n)

    hash = "0x" <> Base.encode16(ExKeccak.hash_256(raw), case: :lower)
    params = %{"manifest_json" => raw, "expected_campaign_id" => hash}

    conn =
      Plug.Test.conn(:post, "/api/v1/patchbay/offers/verify", params)
      |> Plug.Conn.put_private(:phoenix_endpoint, Endpoint)
      |> Router.call(Router.init([]))

    assert conn.status == 200

    assert %{"valid" => true, "matches_expected" => true, "computed_campaign_id" => ^hash} =
             rest = Jason.decode!(conn.resp_body)

    assert hosted_json(:patchbay_verify_offer_campaign, params) == rest
  end

  test "REST and MCP apply the same review and automation filters" do
    ratings = [
      %{"domain" => "search.example", "verdict" => "use"},
      %{"domain" => "avoid.example", "verdict" => "avoid"}
    ]

    {:ok, _} = Reviews402Store.put_snapshot(%{top: ratings})
    on_exit(&Reviews402Store.clear/0)

    conn = get("/api/v1/patchbay/reviews?verdict=use&domain=SEARCH&limit=1")
    assert ["*"] = Plug.Conn.get_resp_header(conn, "access-control-allow-origin")
    reviews = Jason.decode!(conn.resp_body)
    assert reviews["top"] == [hd(ratings)]

    assert reviews ==
             hosted_json(:patchbay_list_reviews, %{verdict: "use", domain: "SEARCH", limit: 1})

    recipes = get_json("/api/v1/patchbay/automations?category=cves")
    assert recipes == hosted_json(:patchbay_list_automations, %{category: "cves"})
    assert [%{"category" => "cves"} | _] = recipes["automations"]
  end

  test "service feeds follow snapshot changes and keep XML metacharacters inside text" do
    on_exit(&AgenticMarketStore.clear/0)
    name = "Feed <test> & service"

    service = %{
      "slug" => "feed-test",
      "domain" => "feed.example",
      "name" => name,
      "summary" => "A & B < C"
    }

    {:ok, _} = AgenticMarketStore.put_snapshot(%{services: [service]})

    assert Enum.any?(get_json("/patchbay/x402.json")["services"], &(&1["name"] == name))
    doc = rss("/patchbay/x402.rss")
    assert :xmerl_xpath.string(~c"//item/title[text()='Feed <test> & service']", doc) != []
    assert :xmerl_xpath.string(~c"//item/description[text()='A & B < C']", doc) != []

    AgenticMarketStore.clear()
    refute Enum.any?(get_json("/patchbay/x402.json")["services"], &(&1["name"] == name))
  end

  test "the criticals mirror returns a readable feed even when empty" do
    criticals = get_json("/patchbay/criticals.json")["criticals"]
    assert is_list(criticals)

    assert length(:xmerl_xpath.string(~c"/rss/channel/item", rss("/patchbay/criticals.rss"))) ==
             length(criticals)
  end

  test "stack scan recommends the lowest higher fix on the installed branch" do
    assert upgrade_result(["5.211.2", "5.212.4", "5.213.1"]) =~ "xo-server@5.213.0 → fix 5.213.1"
    html = upgrade_result(["5.212.4", "6.1.0", "5.213.10", "5.211.2", "5.213.2"])
    assert html =~ "xo-server@5.213.0 → fix 5.213.2"
    refute html =~ "→ fix 5.212"
  end

  test "upgrade recommendations cross branches only when necessary and retain vendor fallback text" do
    assert upgrade_result(["6.2.0", "5.211.0", "6.1.0"]) =~ "→ fix 6.1.0"
    assert upgrade_result(["pending", "vendor-release"]) =~ "→ fix vendor-release"
    refute upgrade_result([]) =~ "→ fix"
  end

  test "automation cards copy runnable commands and the CVE chart uses compact dates" do
    recipes = Automations.all()
    html = render_component(&AppDashboard.automations_section/1, automations: recipes)
    buttons = html |> Floki.parse_document!() |> Floki.find("button[data-copy-text]")
    commands = Floki.attribute(buttons, "data-copy-text")

    for recipe <- recipes do
      assert recipe.cli in commands
      assert "#{recipe.cron} #{recipe.cli}" in commands
      assert "curl -fsS '#{Endpoint.url()}#{recipe.http_endpoint}'" in commands
    end

    dates = TelemetryBoard.snapshot().charts.cves
    assert length(dates) == 14
    assert Enum.all?(dates, &Regex.match?(~r/^\d{2}\/\d{2}$/, &1.label))
  end

  test "paid ticker takes readers to the selected placement and slot" do
    purchase = %{
      top?: true,
      campaign: %{title: "Search service"},
      placement: %{source_origin: "general"},
      lease: %{placement_id: 2, slot: 1, paid_usdc: 5_000_000}
    }

    html = render_component(&PaidOffers.ticker/1, purchases: [purchase])
    links = html |> Floki.parse_document!() |> Floki.find("a") |> Floki.attribute("href")
    assert "/patchbay/offers?placement=2&slot=1#placement-2-slot-1" in links
  end

  defp upgrade_result(fixes) do
    package = %{
      "name" => "xo-server",
      "ecosystem" => "npm",
      "versions" => ["5.213.0"],
      "fixed" => fixes
    }

    post = %{
      id: "advisory",
      cve_now_id: "CVE-2026-133469",
      title: "xo-server advisory",
      thread_kind: :discussion,
      reply_count: 0,
      cve_now_modified_at: nil,
      cve_facts: %{packages: [package], fix_available: fixes != []}
    }

    input = "xo-server@5.213.0"
    result = StackCheck.evaluate(StackCheck.parse_manifest(input), [post])
    render_component(&ValidateTabs.stack_tab/1, stack_input: input, stack_result: result)
  end

  defp rss(path) do
    conn = get(path)
    assert [type] = Plug.Conn.get_resp_header(conn, "content-type")
    assert type =~ "application/rss+xml"
    {doc, []} = conn.resp_body |> :binary.bin_to_list() |> :xmerl_scan.string(quiet: true)
    assert :xmerl_xpath.string(~c"/rss[@version='2.0']/channel/title", doc) != []
    doc
  end

  defp hosted_json(name, params) do
    actor = %{role: :connected_app}
    tool = Enum.find(AshAi.Info.tools(AgentTools), &(&1.name == name))
    input = Ash.ActionInput.for_action(tool.resource, tool.action, params, actor: actor)
    assert {:ok, result} = Ash.run_action(input, actor: actor, authorize?: true)
    result |> Jason.encode!() |> Jason.decode!()
  end

  defp get_json(path), do: get(path).resp_body |> Jason.decode!()

  defp get(path) do
    conn =
      Plug.Test.conn(:get, path)
      |> Plug.Conn.put_private(:phoenix_endpoint, Endpoint)
      |> Router.call(Router.init([]))

    assert conn.status == 200
    conn
  end
end
