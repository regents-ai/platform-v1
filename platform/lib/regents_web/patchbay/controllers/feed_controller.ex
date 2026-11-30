defmodule RegentsWeb.Patchbay.FeedController do
  @moduledoc "Public RSS and JSON views of mirrored advisories and the merged service catalog."

  use RegentsWeb, :controller

  alias Regents.Patchbay.Commerce.Catalog
  alias Regents.Patchbay.Security.Criticals
  alias RegentsWeb.Patchbay.RSS
  alias RegentsWeb.PublicResponse

  def services_json(conn, _params), do: json(conn, %{services: Catalog.all()})

  def services_rss(conn, _params) do
    page = RegentsWeb.Endpoint.url() <> "/patchbay/app"

    items =
      Enum.map(Catalog.all(), fn service ->
        url = page <> "?" <> URI.encode_query(%{q: service["domain"]})
        {service["name"], service["summary"] || "", url}
      end)

    rss(conn, "Patchbay services", "Services in the x402 and MPP directory.", page, items)
  end

  def criticals_json(conn, _params) do
    case criticals() do
      {:ok, feed} -> json(conn, feed)
      {:error, _reason} -> unavailable(conn)
    end
  end

  def criticals_rss(conn, _params) do
    case criticals() do
      {:ok, feed} ->
        items = Enum.map(feed.criticals, &{&1.id, &1.title, &1.patchbay_url})

        rss(
          conn,
          "Patchbay critical advisories",
          "Active criticals from cve.now.",
          RegentsWeb.Endpoint.url() <> "/patchbay/app?tab=criticals",
          items
        )

      {:error, _reason} ->
        unavailable(conn)
    end
  end

  defp criticals do
    if Process.whereis(Regents.Repo) do
      Criticals.list(%{}, origin: RegentsWeb.Endpoint.url())
    else
      {:ok, %{source: "cve.now", count: 0, criticals: [], available: false}}
    end
  end

  defp rss(conn, title, description, page, items) do
    PublicResponse.send_cached(
      conn,
      "application/rss+xml",
      RSS.document(title, description, page, items)
    )
  end

  defp unavailable(conn),
    do:
      conn
      |> put_status(:service_unavailable)
      |> json(%{error: "Critical advisories are temporarily unavailable."})
end
