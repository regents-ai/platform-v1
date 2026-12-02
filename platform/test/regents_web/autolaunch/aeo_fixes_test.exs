defmodule RegentsWeb.Autolaunch.AeoFixesTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias RegentsWeb.{Endpoint, PublicDocuments}
  alias RegentsWeb.Autolaunch.PublicDocuments, as: AutolaunchDocuments

  setup_all do
    {:ok, _} = Application.ensure_all_started(:phoenix)

    children =
      if(Process.whereis(Regents.PubSub), do: [], else: [{Phoenix.PubSub, name: Regents.PubSub}]) ++
        if(Process.whereis(Regents.RateLimiter), do: [], else: [Regents.RateLimiter]) ++
        if(Process.whereis(RegentsWeb.Endpoint),
          do: [],
          else: [{RegentsWeb.Endpoint, server: false}]
        )

    case children do
      [] ->
        :ok

      list ->
        {:ok, sup} = Supervisor.start_link(list, strategy: :one_for_one)

        on_exit(fn ->
          try do
            if Process.alive?(sup), do: Supervisor.stop(sup)
          catch
            :exit, _ -> :ok
          end
        end)

        :ok
    end
  end

  setup do
    for {key, value} <- [
          autolaunch_base_deployment:
            Application.app_dir(:regents, "priv/autolaunch/deployment/base.json"),
          autolaunch_robinhood_deployment:
            Application.app_dir(:regents, "priv/autolaunch/deployment/robinhood.json"),
          autolaunch_base_covered_calls_deployment:
            Application.app_dir(:regents, "priv/autolaunch/deployment/covered-calls.json"),
          earn: :on,
          covered_calls: :on,
          exposure: :on
        ] do
      previous = Application.fetch_env(:regents, key)
      Application.put_env(:regents, key, value)

      on_exit(fn ->
        case previous do
          {:ok, old} -> Application.put_env(:regents, key, old)
          :error -> Application.delete_env(:regents, key)
        end
      end)
    end

    :ok
  end

  defp call_get(path, headers \\ []) do
    conn =
      Enum.reduce(headers, conn(:get, path), fn {k, v}, acc ->
        put_req_header(acc, k, v)
      end)

    Endpoint.call(conn, Endpoint.init([]))
  end

  describe "P0 #1: Markdown negotiation across all 10 core Autolaunch routes" do
    test "Accept: text/markdown returns rich 200 text/markdown with unified Vary header" do
      routes = [
        "/autolaunch/app",
        "/autolaunch/how-it-works",
        "/autolaunch/stock/covered-call",
        "/autolaunch/stock/isolated-afters",
        "/autolaunch/blog",
        "/autolaunch/trade",
        "/autolaunch/earn",
        "/autolaunch/stocks",
        "/autolaunch/auctions",
        "/autolaunch/tokens"
      ]

      for path <- routes do
        conn = call_get(path, [{"accept", "text/markdown"}])

        assert conn.status == 200, "Expected 200 text/markdown on #{path}, got #{conn.status}"
        assert [ct | _] = get_resp_header(conn, "content-type")
        assert String.starts_with?(ct, "text/markdown"), "Expected text/markdown on #{path}"

        assert [vary] = get_resp_header(conn, "vary")
        vary_down = String.downcase(vary)
        assert String.contains?(vary_down, "accept"), "Missing Accept in Vary on #{path}"

        assert String.contains?(vary_down, "accept-encoding"),
               "Missing Accept-Encoding in Vary on #{path}"

        assert byte_size(conn.resp_body) > 700,
               "Expected complete Markdown (> 700B) on #{path}, got #{byte_size(conn.resp_body)}B"
      end
    end
  end

  describe "P0 #2: RSS 2.0 <pubDate> and JSON Feed date_published coverage" do
    test "every <item> in /autolaunch/feed.xml has an RFC 822 UTC <pubDate> and <lastBuildDate>" do
      conn = call_get("/autolaunch/feed.xml")
      assert conn.status == 200
      assert [ct | _] = get_resp_header(conn, "content-type")
      assert String.starts_with?(ct, "application/rss+xml")
      assert conn.resp_body =~ "<lastBuildDate>"

      items = Regex.scan(~r/<item>.*?<\/item>/s, conn.resp_body) |> List.flatten()
      assert items != []

      for item <- items do
        assert item =~
                 ~r/<pubDate>[A-Z][a-z]{2}, \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} (GMT|\+0000)<\/pubDate>/,
               "Missing valid RFC 822 UTC <pubDate> in RSS item: #{String.slice(item, 0, 200)}"
      end
    end

    test "every item in /api/v1/autolaunch/feed.json includes date_published" do
      conn = call_get("/api/v1/autolaunch/feed.json")
      assert conn.status == 200
      payload = Jason.decode!(conn.resp_body)
      assert is_list(payload["items"]) and payload["items"] != []

      for item <- payload["items"] do
        assert is_binary(item["date_published"]),
               "Missing date_published in JSON feed item #{inspect(item["id"])}"

        assert {:ok, _dt, 0} = DateTime.from_iso8601(item["date_published"])
      end
    end
  end

  describe "P0 #3: SoftwareApplication JSON-LD, clean titles, and full landing coverage" do
    test "Autolaunch pages emit SoftwareApplication(Regents Autolaunch) JSON-LD" do
      for path <- [
            "/autolaunch",
            "/autolaunch/app",
            "/autolaunch/stock/covered-call",
            "/autolaunch/earn",
            "/autolaunch/trade",
            "/docs/autolaunch"
          ] do
        graph = PublicDocuments.structured_data_for(path)["@graph"]
        app = Enum.find(graph, &(&1["@type"] == "SoftwareApplication"))
        assert is_map(app), "Missing SoftwareApplication JSON-LD for #{path}"
        assert app["name"] == "Regents Autolaunch"
        assert "Autolaunch" in app["alternateName"]
        assert "https://github.com/regents-ai/autolaunch" in app["sameAs"]
        assert "https://pypi.org/project/regents-cli/" in app["sameAs"]
        assert app["offers"]["price"] == "0"
        assert app["offers"]["priceCurrency"] == "USD"
      end
    end

    test "/autolaunch and /autolaunch/app titles are descriptive with no duplication" do
      home = call_get("/autolaunch", [{"accept", "text/html"}])
      assert home.status == 200

      assert home.resp_body =~
               ~s(<title data-suffix="">Regents Autolaunch — Onchain Stock Offerings, Covered Calls, Earn &amp; Base/Robinhood Trade</title>)

      assert home.resp_body =~ ~s("@type":"SoftwareApplication")
      assert home.resp_body =~ "Isolated After-Hours"
      assert home.resp_body =~ "Multi-Protocol Earn"
      assert home.resp_body =~ "Robinhood"

      app_page = AutolaunchDocuments.page("/autolaunch/app")

      assert app_page[:page_title] ==
               "Markets, Stocks, Covered Calls & Auctions · Regents Autolaunch"

      app_meta =
        PublicDocuments.metadata(
          "/autolaunch/app",
          app_page[:page_title],
          app_page[:page_description]
        )

      assert app_meta.title == "Markets, Stocks, Covered Calls & Auctions · Regents Autolaunch"

      about = AutolaunchDocuments.document("/autolaunch/about").markdown
      assert about =~ "Isolated After-Hours"
      assert about =~ "Multi-Protocol Earn"
      assert about =~ "Base ↔ Robinhood"
    end
  end

  describe "P0 #4: Sitemap includes all public Autolaunch routes with <lastmod>" do
    test "sitemap.xml contains every indexable Autolaunch product, blog, and agent guide route" do
      sitemap = PublicDocuments.sitemap()

      for expected <- [
            "/autolaunch/stock/covered-call",
            "/autolaunch/stock/isolated-afters",
            "/autolaunch/how-it-works",
            "/autolaunch/blog",
            "/autolaunch/convert",
            "/autolaunch/regent",
            "/autolaunch/changelog",
            "/autolaunch/agents/claude-code",
            "/autolaunch/agents/codex",
            "/autolaunch/agents/hermes",
            "/autolaunch/trade",
            "/autolaunch/earn",
            "/autolaunch/stocks",
            "/autolaunch/feed.xml"
          ] do
        assert sitemap =~ "#{expected}</loc>", "Missing #{expected} in sitemap.xml"
      end

      refute sitemap =~ "/autolaunch/upcoming</loc>"
      refute sitemap =~ "/autolaunch/docs</loc>"
    end
  end

  describe "P1 #5: Step 7 docs parity, capabilities.json, public ABIs, and changelog" do
    test "docs and agents.md document scoped /mcp/autolaunch, CLI setup, 8 Covered Call & Earn tools, and live SSE" do
      docs_overview = call_get("/docs/autolaunch", [{"accept", "text/markdown"}]).resp_body
      docs_agents = call_get("/docs/autolaunch/agents", [{"accept", "text/markdown"}]).resp_body
      docs_ref = call_get("/docs/autolaunch/reference", [{"accept", "text/markdown"}]).resp_body
      agents_md = call_get("/autolaunch/agents.md", [{"accept", "text/markdown"}]).resp_body

      for {label, body} <- [
            {"/docs/autolaunch", docs_overview},
            {"/docs/autolaunch/agents", docs_agents},
            {"/docs/autolaunch/reference", docs_ref},
            {"/autolaunch/agents.md", agents_md}
          ] do
        assert body =~ "/mcp/autolaunch", "Missing scoped /mcp/autolaunch in #{label}"

        assert body =~ "claude mcp add --transport http autolaunch",
               "Missing claude mcp add in #{label}"

        assert body =~ "regents protocol agents pair", "Missing pairing command in #{label}"
        assert body =~ "/api/v1/autolaunch/stream", "Missing SSE stream in #{label}"
        assert body =~ "covered_call_book", "Missing covered_call_book in #{label}"
        assert body =~ "covered_call_quote", "Missing covered_call_quote in #{label}"
        assert body =~ "covered_call_positions", "Missing covered_call_positions in #{label}"
        assert body =~ "prepare_covered_call", "Missing prepare_covered_call in #{label}"
        assert body =~ "earn_products", "Missing earn_products in #{label}"
        assert body =~ "earn_quote", "Missing earn_quote in #{label}"
        assert body =~ "earn_positions", "Missing earn_positions in #{label}"
        assert body =~ "prepare_earn", "Missing prepare_earn in #{label}"
        assert body =~ "cross-chain-stock-spread-watch.md", "Missing playbook in #{label}"
      end

      # Broken root links fixed on /docs/autolaunch
      assert docs_overview =~ "/autolaunch/skill.md"
      assert docs_overview =~ "/autolaunch/agents.md"
      assert docs_overview =~ "/autolaunch/llms.txt"
      refute Regex.match?(~r/\(\/skill\.md\)|\(\/agents\.md\)|\(\/llms\.txt\)/, docs_overview)

      # Cross-page contradictions resolved
      assert docs_agents =~ "OAuth 2.1"
      assert agents_md =~ "OAuth 2.1"
      assert docs_agents =~ "autolaunch_trade_quote"

      # Multi-protocol Earn changelog entry present
      changelog = call_get("/autolaunch/changelog", [{"accept", "text/markdown"}]).resp_body
      assert changelog =~ "Multi-Protocol Earn"
      assert changelog =~ "Morpho"
      assert changelog =~ "Spark"
      assert changelog =~ "Compound III"
    end

    test "GET /autolaunch/capabilities.json returns 200 with Autolaunch docs and stream links" do
      conn = call_get("/autolaunch/capabilities.json", [{"accept", "application/json"}])
      assert conn.status == 200
      assert [ct | _] = get_resp_header(conn, "content-type")
      assert String.starts_with?(ct, "application/json")

      body = Jason.decode!(conn.resp_body)
      assert body["product"] == "autolaunch"
      assert body["docs"]["abi_index"] =~ "/autolaunch/contracts/abi"
      assert body["docs"]["stream"] =~ "/api/v1/autolaunch/stream"
      assert body["docs"]["feed_rss"] =~ "/autolaunch/feed.xml"
      assert body["docs"]["feed_json"] =~ "/api/v1/autolaunch/feed.json"
    end

    test "GET /autolaunch/contracts/abi publishes all 15 ABI files and serves each cleanly" do
      index_conn = call_get("/autolaunch/contracts/abi", [{"accept", "application/json"}])
      assert index_conn.status == 200
      index = Jason.decode!(index_conn.resp_body)
      assert index["count"] == 15
      assert length(index["abis"]) == 15

      abi_conn =
        call_get("/autolaunch/contracts/abi/stocks-launchpad-v3.json", [
          {"accept", "application/json"}
        ])

      assert abi_conn.status == 200
      abi = Jason.decode!(abi_conn.resp_body)
      assert is_list(abi) and abi != []

      missing =
        call_get("/autolaunch/contracts/abi/not-a-real-abi.json", [{"accept", "application/json"}])

      assert missing.status == 404
    end
  end

  describe "P2 #6: 301 duplicate consolidations and /api/v1/autolaunch/stocks pagination" do
    test "/autolaunch/upcoming 301s to /autolaunch/stocks preserving query params" do
      conn = call_get("/autolaunch/upcoming?chain=base")
      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["/autolaunch/stocks?chain=base"]
    end

    test "/autolaunch/docs 301s to /docs/autolaunch for browsers and curl" do
      conn = call_get("/autolaunch/docs", [{"accept", "text/html"}])
      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["/docs/autolaunch"]
    end

    test "legacy host autolaunch.sh 301s /docs and /upcoming to canonical regents.sh destinations" do
      origin = Endpoint.url()

      for {path, expected_path} <- [
            {"/docs", "/docs/autolaunch"},
            {"/upcoming", "/autolaunch/stocks"},
            {"/", "/autolaunch"}
          ] do
        conn =
          conn(:get, path)
          |> Map.put(:host, "autolaunch.sh")
          |> Endpoint.call(Endpoint.init([]))

        assert conn.status == 301
        assert get_resp_header(conn, "location") == [origin <> expected_path]
      end
    end

    test "GET /api/v1/autolaunch/stocks paginates by default and traverses cursors cleanly" do
      page1_conn = call_get("/api/v1/autolaunch/stocks", [{"accept", "application/json"}])
      assert page1_conn.status == 200
      page1 = Jason.decode!(page1_conn.resp_body)

      assert page1["count"] == 50
      assert page1["total_count"] > 50
      assert page1["pagination"]["limit"] == 50
      assert page1["pagination"]["has_more"] == true
      assert page1["pagination"]["next_cursor"] == "50"

      page2_conn =
        call_get("/api/v1/autolaunch/stocks?limit=25&cursor=50", [{"accept", "application/json"}])

      assert page2_conn.status == 200
      page2 = Jason.decode!(page2_conn.resp_body)
      assert page2["count"] == 25
      assert page2["pagination"]["cursor"] == "50"
      assert page2["pagination"]["next_cursor"] == "75"
    end
  end
end
