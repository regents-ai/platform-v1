defmodule RegentsWeb.PatchbayTerminalReadings do
  @moduledoc "Small, signed-out readings from the same sources as the Patchbay terminal."

  require Ash.Query

  alias Regents.Patchbay.Commerce.{AgenticMarket, AgenticMarketStore, Catalog}
  alias Regents.Patchbay.Forum
  alias Regents.Patchbay.Forum.{PostAddress, PostSummary}
  alias Regents.Patchbay.Forum.Types.ThreadKind
  alias Regents.Patchbay.Security.Criticals

  @limit 3
  @cache :patchbay_terminal_readings
  @kept :timer.seconds(30)

  def read do
    if Process.whereis(Regents.Repo) do
      %{
        x402: public_reading(:x402, &endpoints/0),
        cves: public_reading(:cves, &advisories/0),
        webmcp: public_reading(:webmcp, &threads/0)
      }
    else
      %{x402: endpoints(), cves: unavailable(), webmcp: unavailable()}
    end
  end

  # Both mounts and all signed-out visitors share just these three public
  # projections. Concurrent misses share the same read. A failed feed can
  # recover after five seconds, independently of the other feed.
  defp public_reading(key, read) do
    case Cachex.fetch(@cache, key, fn _ ->
           feed = read.()
           {:commit, feed, expire: cache_ttl(feed)}
         end) do
      {status, feed} when status in [:ok, :commit] -> feed
      {:error, :no_cache} -> read.()
      {:error, _reason} -> unavailable()
    end
  end

  defp cache_ttl(%{state: :unavailable}), do: :timer.seconds(5)
  defp cache_ttl(_feed), do: @kept

  defp endpoints do
    market = AgenticMarketStore.snapshot()

    case market_rows(market.services) do
      [] -> dated_reading(endpoint_rows(Catalog.raw_services()), Catalog.updated_at())
      rows -> dated_reading(rows, market.synced_at)
    end
  end

  defp market_rows([]), do: []

  defp market_rows(_services) do
    # In a merged service the terminal can keep the curated price for the same
    # path. Only wholly market-sourced entries carry the market sync date.
    Catalog.filter(%{"source" => "agentic.market"})
    |> Stream.filter(&(&1["source"] == "agentic.market"))
    |> endpoint_rows()
  end

  # One listed price per service. A service can also publish free endpoints,
  # or say only that its price varies.
  defp endpoint_rows(services) do
    services
    |> Stream.flat_map(fn service ->
      case Enum.find(service["endpoints"] || [], &quoted_x402?/1) do
        nil -> []
        endpoint -> [endpoint_row(service, endpoint)]
      end
    end)
    |> Enum.take(@limit)
  end

  defp quoted_x402?(%{"protocol" => "x402", "price" => price}) when is_binary(price),
    do: String.contains?(price, "$") and String.match?(price, ~r/[1-9]/)

  defp quoted_x402?(_), do: false

  defp endpoint_row(service, endpoint) do
    path = endpoint["path"]
    host = endpoint["url"] && URI.parse(endpoint["url"]).host
    rail = endpoint["rails"] || AgenticMarket.network_rails(endpoint["network"])
    payment = String.replace_leading(endpoint["price"], "upto ", "Up to ")
    query = URI.encode_query(mode: "x402", tab: "endpoints", protocol: "x402", q: path)

    %{
      title: service["name"],
      meta: words([payment, payment_rail(rail, endpoint["network"])]),
      detail: "#{endpoint["method"]} #{host}#{path}",
      href: "/patchbay/app?" <> query,
      link_label: "View endpoint"
    }
  end

  defp payment_rail([rail | _], _network) do
    rail |> String.split(":") |> Enum.map_join(" ", &rail_word/1)
  end

  defp payment_rail(_, network), do: network
  defp rail_word("usdc"), do: "USDC"
  defp rail_word("usdc_e"), do: "USDC.e"
  defp rail_word(word), do: String.capitalize(word)

  defp advisories do
    case Criticals.list(%{limit: @limit}) do
      {:ok, %{criticals: items}} -> reading(Enum.map(items, &advisory_row/1))
      {:error, _reason} -> unavailable()
    end
  end

  defp advisory_row(item) do
    %{
      title: item.id,
      meta: words([if(item.exploited, do: "CISA KEV"), fix_status(item)]),
      detail: String.replace_prefix(item.title, "#{item.id}: ", ""),
      href: item.cve_now_url,
      link_label: "Read advisory"
    }
  end

  defp fix_status(%{fixed_versions: [_ | _] = versions}),
    do: "Fix listed · " <> (versions |> Enum.take(2) |> Enum.join(" / "))

  defp fix_status(%{fix_available: true}), do: "Fix listed"
  defp fix_status(_), do: "No fix listed"

  defp threads do
    query =
      PostAddress.report_query()
      |> Ash.Query.filter(
        not demo_fixture and is_nil(cve_now_id) and is_nil(incident) and is_nil(techtree_digest) and
          ("webmcp" in topic_tags or not is_nil(tool_id))
      )

    case Forum.list_recent_reports(query: query, page: [limit: @limit], load: [:reply_count]) do
      {:ok, %{results: posts}} -> reading(Enum.map(posts, &thread_row/1))
      {:error, _reason} -> unavailable()
    end
  end

  defp thread_row(post) do
    replies = if post.reply_count == 1, do: "1 reply", else: "#{post.reply_count} replies"

    %{
      title: PostSummary.post_title(post),
      meta: words([post.site.origin, replies]),
      detail: words([ThreadKind.label(post.thread_kind) | Enum.take(post.tool_names, 2)]),
      href: PostAddress.path(post),
      link_label: "Read thread"
    }
  end

  defp words(items), do: items |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  defp dated_reading(rows, <<year_month_day::binary-size(10), _::binary>>) do
    case Date.from_iso8601(year_month_day) do
      {:ok, date} -> Map.put(reading(rows), :as_of, Calendar.strftime(date, "%b %-d, %Y"))
      _ -> reading(rows)
    end
  end

  defp dated_reading(rows, _undated), do: reading(rows)

  defp reading([]), do: %{state: :empty, rows: []}
  defp reading(rows), do: %{state: :ready, rows: rows}
  defp unavailable, do: %{state: :unavailable, rows: []}
end
