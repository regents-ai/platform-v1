defmodule RegentsWeb.Autolaunch.SyndicationController do
  @moduledoc "JSON Feed and RSS views of the same public auctions, markets, vaults and skills."
  use RegentsWeb, :controller

  alias Regents.Autolaunch.{Automations, Earn, Trade}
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

    PublicResponse.send_cached(conn, "application/feed+json", Jason.encode!(feed))
  end

  def feed_xml(conn, _params) do
    origin = RegentsWeb.Endpoint.url()
    entries = Enum.map_join(items(origin), &rss_item/1)

    rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
    <title>Autolaunch</title><link>#{xml(origin)}/autolaunch</link>
    <description>Auctions, stock markets, Earn vaults and recurring agent reads.</description>
    #{entries}</channel></rss>
    """

    PublicResponse.send_cached(conn, "application/rss+xml", rss)
  end

  defp items(origin) do
    {:ok, %{automations: skills}} = Automations.list()

    auction_items(origin) ++
      stock_items(origin) ++
      vault_items(origin) ++
      Enum.map(skills, fn skill ->
        item(origin <> skill.bundle_url, skill.title, skill.instructions, "Automation")
      end)
  end

  defp auction_items(origin) do
    auctions =
      if Process.whereis(MarketAnswer.cache()) do
        MarketAnswer.auctions(%{"limit" => "20", "sort" => "newest"})
      end

    case auctions do
      {:ok, %{data: auctions}} ->
        Enum.map(auctions, fn auction ->
          item(
            origin <> "/api/v1/autolaunch/auctions/" <> URI.encode(auction.id),
            auction.title,
            "#{auction.chain} · #{auction.state} · #{auction.token_symbol}",
            "Auction"
          )
        end)

      _unavailable ->
        [
          item(
            origin <> "/autolaunch/auctions",
            "Auction markets",
            "Latest auction data is unavailable.",
            "Auction"
          )
        ]
    end
  end

  defp stock_items(origin) do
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
        "Stock"
      )
    end)
  end

  defp vault_items(origin) do
    Enum.map(Earn.Catalog.products(), fn product ->
      url = origin <> "/api/v1/autolaunch/earn/products"

      %{
        item(
          url,
          product.market,
          "#{product.protocol} · #{product.asset} · #{Earn.Catalog.chain_name(product)}",
          "Earn"
        )
        | id: url <> "#" <> URI.encode(product.id)
      }
    end)
  end

  defp item(url, title, content, tag),
    do: %{id: url, url: url, title: title, content_text: content, tags: [tag]}

  defp rss_item(item) do
    """
    <item><guid isPermaLink="false">#{xml(item.id)}</guid><link>#{xml(item.url)}</link>
    <title>#{xml(item.title)}</title><description>#{xml(item.content_text)}</description>
    <category>#{xml(List.first(item.tags) || "")}</category></item>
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
