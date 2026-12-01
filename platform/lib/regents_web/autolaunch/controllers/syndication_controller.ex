defmodule RegentsWeb.Autolaunch.SyndicationController do
  @moduledoc "JSON Feed and RSS views of the same public auctions, markets, vaults and skills."
  use RegentsWeb, :controller

  alias Regents.Autolaunch.{Automations, Earn, MarketIntelligence, Trade}
  alias RegentsWeb.Autolaunch.MarketAnswer
  alias RegentsWeb.PublicResponse

  def bundle(conn, %{"slug" => filename}) do
    case Automations.bundle(filename) do
      {:ok, markdown} ->
        conn
        |> put_resp_header("content-disposition", ~s(attachment; filename="SKILL.md"))
        |> PublicResponse.send_cached("text/markdown", markdown)

      :error ->
        send_resp(conn, 404, "Unknown automation")
    end
  end

  def feed_json(conn, _params) do
    origin = RegentsWeb.Endpoint.url()

    feed = %{
      version: "https://jsonfeed.org/version/1.1",
      title: "Autolaunch",
      home_page_url: origin <> "/autolaunch",
      feed_url: origin <> "/api/v1/autolaunch/feed.json",
      items: items(origin)
    }

    send_feed(conn, "application/feed+json", Jason.encode!(feed))
  end

  def feed_xml(conn, _params) do
    origin = RegentsWeb.Endpoint.url()
    observed_at = fallback_timestamp()
    feed_items = items(origin, observed_at)
    entries = Enum.map_join(feed_items, &rss_item(&1, observed_at))
    build_date = MarketIntelligence.rfc2822(observed_at)

    rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
    <title>Autolaunch</title><link>#{xml(origin)}/autolaunch</link>
    <description>Auctions, stock markets, Earn vaults and recurring agent reads.</description>
    <lastBuildDate>#{xml(build_date)}</lastBuildDate>
    #{entries}</channel></rss>
    """

    send_feed(conn, "application/rss+xml", rss)
  end

  defp send_feed(conn, media, body) do
    conn
    |> register_before_send(&put_resp_header(&1, "cache-control", "public, max-age=30"))
    |> PublicResponse.send_cached(media, body)
  end

  defp items(origin, fallback_at \\ nil) do
    {:ok, %{automations: skills}} = Automations.list()

    # The public market cache is supervised on serving nodes. Offline readers
    # can still supply observations through the dedicated intelligence cache.
    fallback = if Process.whereis(Regents.Autolaunch.Supervisor), do: MarketAnswer.cache()
    snapshot = MarketIntelligence.snapshot(fallback_cache: fallback)
    published_at = snapshot[:observed_at] || fallback_at || fallback_timestamp()

    MarketIntelligence.feed_items(origin, snapshot) ++
      auction_items(origin, published_at) ++
      stock_items(origin, published_at) ++
      vault_items(origin, published_at) ++
      Enum.map(skills, fn skill ->
        item(
          origin <> skill.bundle_url,
          skill.title,
          skill.instructions,
          "Automation",
          published_at
        )
      end)
  end

  defp fallback_timestamp,
    do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp auction_items(origin, fallback_at) do
    case recent_auctions() do
      {:ok, %{data: auctions}} ->
        Enum.map(auctions, &auction_item(origin, &1, fallback_at))

      _unavailable ->
        [
          item(
            origin <> "/autolaunch/auctions",
            "Auction markets",
            "Latest auction data is unavailable.",
            "Auction",
            fallback_at
          )
        ]
    end
  end

  defp recent_auctions do
    cache = MarketAnswer.cache()
    params = %{"limit" => "20", "sort" => "newest"}

    if Process.whereis(cache) do
      case Cachex.get(cache, params) do
        {:ok, nil} -> read_recent_auctions(params)
        cached -> cached
      end
    end
  catch
    :exit, _restarting -> nil
  end

  defp read_recent_auctions(params) do
    supervisor = Regents.Autolaunch.TaskSupervisor

    if Process.whereis(Regents.Repo) && Process.whereis(supervisor) do
      task = Task.Supervisor.async_nolink(supervisor, fn -> MarketAnswer.auctions(params) end)

      case Task.yield(task, 150) || Task.shutdown(task, :brutal_kill) do
        {:ok, result} -> result
        _unavailable -> nil
      end
    end
  end

  defp auction_item(origin, auction, fallback_at) do
    published_at =
      with date when is_binary(date) <- auction[:opened_at],
           {:ok, parsed, _offset} <- DateTime.from_iso8601(date) do
        DateTime.to_iso8601(parsed)
      else
        _undated -> fallback_at
      end

    item(
      origin <>
        "/api/v1/autolaunch/auctions/" <> URI.encode(auction.id, &URI.char_unreserved?/1),
      auction.title,
      "#{auction.chain} · #{auction.state} · #{auction.token_symbol}",
      "Auction",
      published_at
    )
  end

  defp stock_items(origin, published_at) do
    [:base, :robinhood]
    |> Enum.flat_map(&Trade.Catalog.assets/1)
    |> Enum.filter(&(&1.category == "stock"))
    |> Enum.map(fn asset ->
      currency = if asset.chain == :base, do: "USDC", else: "USDG"

      url =
        origin <>
          "/api/v1/autolaunch/trade/quote?" <>
          URI.encode_query(chain: asset.chain, sell: currency, buy: asset.symbol, amount: "100")

      item(
        url,
        asset.symbol,
        "#{asset.name} on #{Trade.Catalog.chain_name(asset.chain)}. Read the current 100 #{currency} quote.",
        "Stock",
        published_at
      )
    end)
  end

  defp vault_items(origin, published_at) do
    Enum.map(Earn.Catalog.products(), fn product ->
      url = origin <> "/api/v1/autolaunch/earn/products"

      %{
        item(
          url,
          product.market,
          "#{product.protocol} · #{product.asset} · #{Earn.Catalog.chain_name(product)}",
          "Earn",
          published_at
        )
        | id: url <> "#" <> URI.encode(product.id)
      }
    end)
  end

  defp item(url, title, content, tag, date_published),
    do: %{
      id: url,
      url: url,
      title: title,
      content_text: content,
      tags: [tag],
      date_published: date_published
    }

  defp rss_item(item, fallback_at) do
    date = MarketIntelligence.rfc2822(item[:date_published] || fallback_at)
    pub_date = if date, do: "<pubDate>#{xml(date)}</pubDate>", else: ""
    categories = Enum.map_join(item.tags, &("<category>" <> xml(&1) <> "</category>"))

    """
    <item><guid isPermaLink="false">#{xml(item.id)}</guid><link>#{xml(item.url)}</link>
    <title>#{xml(item.title)}</title><description>#{xml(item.content_text)}</description>
    #{pub_date}#{categories}</item>
    """
  end

  defp xml(value) do
    value
    |> String.replace(
      ~r/[^\x{9}\x{A}\x{D}\x{20}-\x{D7FF}\x{E000}-\x{FFFD}\x{10000}-\x{10FFFF}]/u,
      ""
    )
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
  end
end
