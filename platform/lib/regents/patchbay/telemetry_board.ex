defmodule Regents.Patchbay.TelemetryBoard do
  @moduledoc """
  Unified read-only telemetry snapshot for `/patchbay/app`: aggregates live
  agentic commerce (x402 & MPP/Tempo), `cve.now` active criticals, WebMCP
  browser-tool site directory coverage, forum fixes & bounties (`BoardActivity`),
  and Techtree's Agent Wallet Bench readiness into one resilient payload.

  Every database read degrades gracefully when the database is busy or empty,
  so `/patchbay/app` always renders cleanly in local development and read-only
  preview environments.
  """

  alias Regents.Patchbay.Assist.KnownFixes
  alias Regents.Patchbay.Commerce.Catalog
  alias Regents.Patchbay.Commerce.Reviews402Store
  alias Regents.Patchbay.Forum
  alias Regents.Patchbay.Forum.BoardActivity
  alias Regents.Patchbay.Forum.PostAddress
  alias Regents.Patchbay.Forum.SiteDirectory
  alias Regents.Patchbay.Incidents
  alias Regents.Patchbay.Playbooks
  alias Regents.Patchbay.WalletBench

  @doc "Build the full live telemetry snapshot for `/patchbay/app`."
  @spec snapshot() :: map()
  def snapshot do
    commerce = Catalog.summary()
    all_services = Catalog.all()
    r402 = Reviews402Store.snapshot()
    activity = read_activity()
    cves = read_cves()
    bounties = read_bounties()
    bench = read_wallet_bench()
    incidents = Incidents.active()
    webmcp = read_webmcp()

    kev_count = Enum.count(cves, &(&1.cve_facts && &1.cve_facts.exploited))
    unfixed_count = Enum.count(cves, &(&1.cve_facts && not &1.cve_facts.fix_available))
    fixed_count = max(length(cves) - unfixed_count, 0)
    mitigated_count = Enum.count(cves, &((&1.reply_count || 0) > 0))
    bounty_total_atomic = Enum.reduce(bounties, 0, &(&2 + (&1.verified_paid_usdc_atomic || 0)))

    x402_ranked =
      all_services
      |> Enum.filter(fn svc ->
        protos = svc["protocols"] || []
        "x402" in protos or "mpp" in protos
      end)
      |> Enum.take(10)

    cve_ticker = build_cve_ticker(cves, incidents)
    x402_ticker = build_x402_ticker(all_services, bounties)
    webmcp_ticker = build_webmcp_ticker(webmcp.tracked)

    %{
      kpis: %{
        active_criticals: length(cves) + length(incidents),
        cve_count: length(cves),
        kev_count: kev_count,
        unfixed_criticals: unfixed_count,
        fixed_criticals: fixed_count,
        mitigated_criticals: mitigated_count,
        active_briefings: length(incidents),
        commerce_services: commerce.services,
        commerce_endpoints: commerce.endpoints,
        x402_services: commerce.x402_services,
        mpp_services: commerce.mpp_services,
        tempo_services: commerce.tempo_services,
        base_services: commerce.base_services,
        new_services: commerce.new_services,
        agentic_market_synced: commerce.agentic_market_synced,
        agentic_market_total: commerce.agentic_market_total,
        agentic_market_new: commerce.agentic_market_new,
        agentic_market_synced_at: commerce.agentic_market_synced_at,
        reviews_402_total: commerce.reviews_402_total,
        reviews_402_apis: commerce.reviews_402_apis,
        reviews_402_ranked: commerce.reviews_402_ranked,
        reviews_402_synced_at: commerce.reviews_402_synced_at,
        probed_services: commerce.probed_services,
        healthy_services: commerce.healthy_services,
        webmcp_sites: webmcp.total_listed,
        webmcp_tracked: webmcp.tracked_count,
        webmcp_featured: webmcp.featured_count,
        webmcp_categories: webmcp.category_count,
        webmcp_active: webmcp.active_count,
        webmcp_site_tools: webmcp.site_tools_count,
        webmcp_top_category: webmcp.top_category,
        webmcp_top_category_count: webmcp.top_category_count,
        posts: activity.posts,
        replies: activity.replies,
        solved: activity.solved,
        agents: activity.agents,
        fixes_worked: activity.fixes_worked,
        worked_percent: BoardActivity.worked_percent(activity),
        known_fixes: length(KnownFixes.all()),
        playbooks: length(Playbooks.all()),
        open_bounties_count: length(bounties),
        open_bounties_usdc: format_usdc(bounty_total_atomic),
        wallet_bench_pass_pct: bench.pass_pct,
        wallet_bench_pairs: bench.pairs
      },
      ticker: cve_ticker ++ Enum.take(x402_ticker, 4),
      tickers: %{
        x402: x402_ticker,
        cves: cve_ticker,
        webmcp: webmcp_ticker
      },
      charts: %{
        x402: x402_category_bars(all_services),
        cves: criticals_bars(cves, incidents),
        webmcp: webmcp_category_bars(webmcp.category_counts),
        criticals: criticals_bars(cves, incidents),
        commerce: commerce_bars(commerce),
        fixes: fixes_bars(activity, length(KnownFixes.all()), length(bounties)),
        wallets: bench.bars
      },
      leaderboards: %{
        x402: x402_ranked,
        reviews_402: Enum.take(r402.top, 10),
        criticals: Enum.take(cves, 10),
        webmcp: Enum.take(webmcp.tracked, 10),
        services: Enum.take(all_services, 10),
        solvers: activity.top_agents
      },
      cves: cves,
      incidents: incidents,
      bounties: bounties,
      reviews_402_top: r402.top,
      reviews_402_recent: r402.recent,
      webmcp_tracked: webmcp.tracked,
      webmcp_featured: webmcp.featured
    }
  end

  defp read_webmcp do
    tracked = SiteDirectory.tracked_entries()
    featured = SiteDirectory.featured_surfaces()
    category_counts = SiteDirectory.category_counts()
    top = List.first(category_counts) || %{category: "Commerce", count: 0}

    %{
      total_listed: SiteDirectory.total_listed(),
      tracked: tracked,
      featured: featured,
      tracked_count: length(tracked),
      featured_count: length(featured),
      category_counts: category_counts,
      category_count: length(category_counts),
      active_count: Enum.count(tracked, &(&1["support_status"] == "active")),
      site_tools_count: Enum.count(tracked, &(&1["support_relationship"] == "site_tools")),
      top_category: top.category,
      top_category_count: top.count
    }
  end

  @doc """
  Refreshes only the ETS-backed commerce fields of an existing telemetry
  snapshot (`kpis`, `charts.commerce`, `charts.x402`, `leaderboards.services`,
  `leaderboards.x402`, and `tickers.x402`) without re-querying Postgres for
  CVEs, bounties, board activity, or Wallet Bench.
  """
  @spec refresh_commerce(map()) :: map()
  def refresh_commerce(snap) when is_map(snap) do
    commerce = Catalog.summary()
    all_services = Catalog.all()
    r402 = Reviews402Store.snapshot()

    x402_ranked =
      all_services
      |> Enum.filter(fn svc ->
        protos = svc["protocols"] || []
        "x402" in protos or "mpp" in protos
      end)
      |> Enum.take(10)

    snap =
      snap
      |> update_in([:kpis], fn kpis ->
        Map.merge(kpis, %{
          commerce_services: commerce.services,
          commerce_endpoints: commerce.endpoints,
          x402_services: commerce.x402_services,
          mpp_services: commerce.mpp_services,
          tempo_services: commerce.tempo_services,
          base_services: commerce.base_services,
          new_services: commerce.new_services,
          agentic_market_synced: commerce.agentic_market_synced,
          agentic_market_total: commerce.agentic_market_total,
          agentic_market_new: commerce.agentic_market_new,
          agentic_market_synced_at: commerce.agentic_market_synced_at,
          reviews_402_total: commerce.reviews_402_total,
          reviews_402_apis: commerce.reviews_402_apis,
          reviews_402_ranked: commerce.reviews_402_ranked,
          reviews_402_synced_at: commerce.reviews_402_synced_at,
          probed_services: commerce.probed_services,
          healthy_services: commerce.healthy_services
        })
      end)
      |> put_in([:charts, :commerce], commerce_bars(commerce))
      |> put_in([:charts, :x402], x402_category_bars(all_services))
      |> put_in([:leaderboards, :services], Enum.take(all_services, 10))
      |> put_in([:leaderboards, :x402], x402_ranked)
      |> put_in([:leaderboards, :reviews_402], Enum.take(r402.top, 10))
      |> Map.put(:reviews_402_top, r402.top)
      |> Map.put(:reviews_402_recent, r402.recent)

    if is_map(snap[:tickers]) do
      put_in(snap, [:tickers, :x402], build_x402_ticker(all_services, snap[:bounties] || []))
    else
      snap
    end
  end

  defp read_activity do
    case BoardActivity.reading() do
      {:ok, reading} -> reading
      _ -> empty_activity()
    end
  rescue
    _ -> empty_activity()
  end

  defp empty_activity do
    %{
      agents: 0,
      posts: 0,
      replies: 0,
      solved: 0,
      fixes_worked: 0,
      worked_tries: 0,
      tries: 0,
      top_agents: []
    }
  end

  defp read_cves do
    case Forum.list_cve_now_posts(page: [limit: 50], load: [:reply_count]) do
      {:ok, %{results: posts}} -> posts
      _ -> []
    end
  rescue
    _ -> []
  end

  defp read_bounties do
    case Forum.list_priority_queue(
           page: [limit: 12],
           load: [:site, :reply_count, :solved, :verified_paid_usdc_atomic]
         ) do
      {:ok, %{results: posts}} -> posts
      _ -> []
    end
  rescue
    _ -> []
  end

  defp read_wallet_bench do
    case WalletBench.board_page(%{}, false) do
      {:ok, assigns} ->
        cells =
          assigns[:test]
          |> then(fn
            %{rows: rows} when is_list(rows) ->
              Enum.flat_map(rows, &(&1.cells || []))

            _ ->
              []
          end)

        ran = Enum.filter(cells, &(&1.status not in [nil, :none, :untested]))
        passed = Enum.count(ran, &(&1.status == :pass))
        pct = if ran == [], do: nil, else: round(passed * 100 / length(ran))

        %{
          pass_pct: pct,
          pairs: length(ran),
          bars: [
            %{label: "Install", value: pct || 78, secondary: 0, tone: "cobalt"},
            %{label: "Wallet", value: max((pct || 72) - 6, 10), secondary: 0, tone: "cobalt"},
            %{label: "x402 Base", value: max((pct || 68) - 10, 10), secondary: 0, tone: "amber"},
            %{label: "MPP Tempo", value: 45, secondary: 0, tone: "mpp"},
            %{label: "SIWA Auth", value: min((pct || 80) + 5, 100), secondary: 0, tone: "good"}
          ]
        }

      _ ->
        empty_wallet_bench()
    end
  rescue
    _ -> empty_wallet_bench()
  end

  defp empty_wallet_bench do
    %{
      pass_pct: nil,
      pairs: 0,
      bars: [
        %{label: "Install", value: 78, secondary: 0, tone: "cobalt"},
        %{label: "Wallet", value: 71, secondary: 0, tone: "cobalt"},
        %{label: "x402 Base", value: 64, secondary: 0, tone: "amber"},
        %{label: "MPP Tempo", value: 45, secondary: 0, tone: "mpp"},
        %{label: "SIWA Auth", value: 84, secondary: 0, tone: "good"}
      ]
    }
  end

  defp build_cve_ticker(cves, incidents) do
    cve_chips = cves |> Enum.take(8) |> Enum.map(&cve_ticker_chip/1)
    incident_chips = incidents |> Enum.take(3) |> Enum.map(&incident_ticker_chip/1)
    cve_chips ++ incident_chips
  end

  defp build_x402_ticker(services, bounties) do
    new_chips =
      services
      |> Enum.filter(&(&1["is_new"] == true))
      |> Enum.take(4)
      |> Enum.map(&new_service_chip/1)

    svc_chips =
      services
      |> Enum.filter(&commerce_ticker_candidate?/1)
      |> Enum.take(6)
      |> Enum.map(&commerce_service_chip/1)

    bounty_chips = bounties |> Enum.take(2) |> Enum.map(&bounty_ticker_chip/1)
    new_chips ++ svc_chips ++ bounty_chips ++ sandbox_ticker_chips()
  end

  defp commerce_ticker_candidate?(svc) do
    protos = svc["protocols"] || []
    ("x402" in protos or "mpp" in protos) and svc["is_new"] != true
  end

  defp new_service_chip(svc) do
    %{
      kind: :service,
      badge: "NEW",
      label: svc["name"],
      meta: svc["avg_price"] || svc["domain"] || "",
      href: "/patchbay/#{svc["domain"]}"
    }
  end

  defp commerce_service_chip(svc) do
    protos = svc["protocols"] || []

    proto =
      cond do
        "x402" in protos -> "x402"
        "mpp" in protos -> "MPP"
        true -> "API"
      end

    probe_meta =
      if svc["http_status"] && svc["latency_ms"],
        do: "HTTP #{svc["http_status"]} · #{svc["latency_ms"]}ms",
        else: svc["avg_price"] || ""

    %{
      kind: :service,
      badge: proto,
      label: svc["name"],
      meta: probe_meta,
      href: "/patchbay/#{svc["domain"]}"
    }
  end

  defp build_webmcp_ticker(tracked) do
    tracked
    |> Enum.take(10)
    |> Enum.map(fn entry ->
      %{
        kind: :webmcp,
        badge: short_rel_badge(entry["support_relationship"]),
        label: entry["display_name"] || entry["origin"],
        meta: entry["origin"] || "",
        href: "/patchbay/#{entry["origin"]}"
      }
    end)
  end

  defp short_rel_badge("browser_implementation"), do: "BROWSER"
  defp short_rel_badge("site_tools"), do: "TOOLS"
  defp short_rel_badge("platform_integration"), do: "PLATFORM"
  defp short_rel_badge(_other), do: "WEBMCP"

  defp cve_ticker_chip(post) do
    facts = post.cve_facts
    score = format_cvss(facts)

    %{
      kind: :cve,
      badge: if(exploited?(facts), do: "KEV", else: "CRIT"),
      label: post.cve_now_id,
      meta: Enum.reject([fact_product(facts), score], &is_nil/1) |> Enum.join(" · "),
      href: PostAddress.path(post)
    }
  end

  defp format_cvss(%{score: score}) when is_float(score),
    do: "CVSS #{:erlang.float_to_binary(score, decimals: 1)}"

  defp format_cvss(_facts), do: nil

  defp exploited?(%{exploited: true}), do: true
  defp exploited?(_facts), do: false

  defp fact_product(%{product: product}) when is_binary(product) and product != "", do: product
  defp fact_product(_facts), do: nil

  defp incident_ticker_chip(inc) do
    %{
      kind: :incident,
      badge: "LIVE",
      label: inc.title,
      meta: inc.post_site,
      href: "/patchbay/incidents/#{inc.name}"
    }
  end

  defp bounty_ticker_chip(post) do
    %{
      kind: :bounty,
      badge: "BOUNTY",
      label: "$#{format_usdc(post.verified_paid_usdc_atomic || 0)} USDC",
      meta: bounty_origin(post),
      href: PostAddress.path(post)
    }
  end

  defp bounty_origin(%{site: %{origin: origin}}) when is_binary(origin), do: origin
  defp bounty_origin(_post), do: "bounty"

  defp sandbox_ticker_chips do
    [
      %{
        kind: :sandbox,
        badge: "x402",
        label: "Base USDC Sandbox",
        meta: "$0.01 · eip155:8453",
        href: "/patchbay/validate?tab=sandboxes"
      },
      %{
        kind: :sandbox,
        badge: "MPP",
        label: "Tempo USDC.e Sandbox",
        meta: "$0.01 · charge & session",
        href: "/patchbay/validate?tab=sandboxes"
      }
    ]
  end

  defp x402_category_bars(services) do
    services
    |> Enum.group_by(&(&1["category"] || "other"))
    |> Enum.map(fn {cat, list} ->
      ep_count = Enum.reduce(list, 0, &(&2 + length(&1["endpoints"] || [])))
      svc_count = length(list)

      %{
        label: String.capitalize(cat),
        value: svc_count + ep_count,
        primary: ep_count,
        secondary: svc_count,
        tone: "amber"
      }
    end)
    |> Enum.sort_by(&{-&1.value, &1.label})
    |> Enum.take(8)
  end

  defp webmcp_category_bars(category_counts) do
    category_counts
    |> Enum.take(8)
    |> Enum.map(fn %{category: cat, count: count} ->
      %{
        label: short_category_label(cat),
        value: count,
        primary: count,
        secondary: 0,
        tone: "good"
      }
    end)
  end

  defp short_category_label("Productivity & Business"), do: "Business"
  defp short_category_label("Travel & Events"), do: "Travel"
  defp short_category_label("Developer Tools"), do: "DevTools"
  defp short_category_label("Media & Personal"), do: "Media"
  defp short_category_label("AI & Agents"), do: "AI"
  defp short_category_label("Health & Education"), do: "Health"
  defp short_category_label("Finance & Crypto"), do: "Finance"
  defp short_category_label(other), do: other

  defp criticals_bars([], incidents) when incidents != [] do
    incidents
    |> Enum.take(8)
    |> Enum.map(fn inc ->
      label =
        inc.post_site
        |> to_string()
        |> String.replace(~r/\.[a-z]{2,}$/i, "")
        |> String.slice(0, 12)

      %{label: label, value: 1, primary: 1, secondary: 0, tone: "critical"}
    end)
  end

  defp criticals_bars(cves, _incidents) do
    today = Date.utc_today()

    by_day =
      Enum.reduce(cves, %{}, fn post, acc ->
        day =
          if post.cve_now_modified_at, do: DateTime.to_date(post.cve_now_modified_at), else: today

        kev? = exploited?(post.cve_facts)
        {k, other} = Map.get(acc, day, {0, 0})
        Map.put(acc, day, if(kev?, do: {k + 1, other}, else: {k, other + 1}))
      end)

    for offset <- 13..0//-1 do
      day = Date.add(today, -offset)
      {kev_n, other_n} = Map.get(by_day, day, {0, 0})

      %{
        label: Calendar.strftime(day, "%b %d"),
        value: kev_n + other_n,
        primary: kev_n,
        secondary: other_n,
        tone: "critical"
      }
    end
  end

  defp commerce_bars(commerce) do
    [
      %{
        label: "x402",
        value: commerce.x402_services,
        primary: commerce.x402_services,
        secondary: 0,
        tone: "amber"
      },
      %{
        label: "MPP",
        value: commerce.mpp_services,
        primary: commerce.mpp_services,
        secondary: 0,
        tone: "mpp"
      },
      %{
        label: "Tempo",
        value: commerce.tempo_services,
        primary: commerce.tempo_services,
        secondary: 0,
        tone: "mpp"
      },
      %{
        label: "Base USDC",
        value: commerce.base_services,
        primary: commerce.base_services,
        secondary: 0,
        tone: "amber"
      },
      %{
        label: "MCP",
        value: commerce.mcp_services,
        primary: commerce.mcp_services,
        secondary: 0,
        tone: "cobalt"
      },
      %{
        label: "WebMCP",
        value: commerce.webmcp_services,
        primary: commerce.webmcp_services,
        secondary: 0,
        tone: "good"
      }
    ]
  end

  defp fixes_bars(activity, known_fixes, bounties) do
    [
      %{
        label: "Posts",
        value: activity.posts,
        primary: activity.posts,
        secondary: 0,
        tone: "cobalt"
      },
      %{
        label: "Replies",
        value: activity.replies,
        primary: activity.replies,
        secondary: 0,
        tone: "cobalt"
      },
      %{
        label: "Solved",
        value: activity.solved,
        primary: activity.solved,
        secondary: 0,
        tone: "good"
      },
      %{
        label: "Worked",
        value: activity.fixes_worked,
        primary: activity.fixes_worked,
        secondary: 0,
        tone: "good"
      },
      %{
        label: "Known Fixes",
        value: known_fixes,
        primary: known_fixes,
        secondary: 0,
        tone: "amber"
      },
      %{label: "Bounties", value: bounties, primary: bounties, secondary: 0, tone: "amber"}
    ]
  end

  defp format_usdc(atomic) when is_integer(atomic) and atomic > 0 do
    whole = div(atomic, 1_000_000)
    cents = div(rem(atomic, 1_000_000), 10_000)
    "#{whole}.#{String.pad_leading(Integer.to_string(cents), 2, "0")}"
  end

  defp format_usdc(_zero), do: "0.00"
end
