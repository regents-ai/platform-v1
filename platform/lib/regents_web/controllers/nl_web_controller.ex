defmodule RegentsWeb.NLWebController do
  @moduledoc "NLWeb conversational search over the published Regents documentation."

  use RegentsWeb, :controller

  alias RegentsWeb.{Docs, PublicDocuments, PublicResponse}

  @version "0.55"
  @meta %{response_type: "answer", version: @version, response_format: "conversational_search"}
  @stop_words ~w(a an about are can do does for how i in is me my of on the to what where with)
  @feeds [
    {"/feeds/docs.jsonl", "structuredData/schema.org"},
    {"/articles/feed.xml", "structuredData/rss"},
    {"/paper-pro-daily/feed.xml", "structuredData/rss"}
  ]

  def schema_map(conn, _params) do
    entries =
      Enum.map_join(@feeds, "\n", fn {path, type} ->
        url =
          path
          |> PublicDocuments.url()
          |> Phoenix.HTML.html_escape()
          |> Phoenix.HTML.safe_to_string()

        "<url><loc>#{url}</loc><sf:contentType>#{type}</sf:contentType></url>"
      end)

    body = """
    <?xml version="1.0" encoding="UTF-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:sf="http://schema.org/schemas/schemafeed/0.1">
    #{entries}
    </urlset>
    """

    PublicResponse.send_cached(conn, "application/xml", body)
  end

  def docs_feed(conn, _params) do
    lines =
      Enum.map(Docs.Pages.all(), fn page ->
        {name, description} = Docs.heading(page)
        [Jason.encode_to_iodata!(article(name, description, page.path)), "\n"]
      end)

    PublicResponse.send_cached(conn, "application/x-jsonlines", lines)
  end

  def ask(conn, _params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with [type] <- get_req_header(conn, "content-type"),
         {:ok, "application", "json", _} <- Plug.Conn.Utils.media_type(type) do
      search(conn, conn.body_params)
    else
      _ -> failure(conn, 415, "INVALID_QUERY", "Send an application/json body.")
    end
  end

  defp search(conn, %{"query" => %{"text" => text}} = params)
       when is_binary(text) and byte_size(text) in 1..512 do
    prefer = Map.get(params, "prefer", %{})

    cond do
      not is_map(prefer) or not is_boolean(Map.get(prefer, "streaming", false)) ->
        failure(
          conn,
          400,
          "INVALID_QUERY",
          "Use a prefer object with an optional streaming boolean."
        )

      Map.get(prefer, "response_format", "conversational_search") != "conversational_search" ->
        failure(conn, 200, "UNSUPPORTED_FORMAT", "Use the conversational_search response format.")

      Map.get(prefer, "mode", "list") != "list" ->
        failure(conn, 200, "UNSUPPORTED_MODE", "Use list mode to find public documentation.")

      String.trim(text) == "" ->
        invalid_query(conn)

      true ->
        results = matches(text)

        if Map.get(prefer, "streaming", accepts_stream?(conn)) do
          stream(conn, results)
        else
          json(conn, %{_meta: @meta, results: results})
        end
    end
  end

  defp search(conn, _params), do: invalid_query(conn)

  defp invalid_query(conn),
    do: failure(conn, 400, "INVALID_QUERY", "Provide query.text with 1 to 512 UTF-8 bytes.")

  defp failure(conn, status, code, message) do
    conn
    |> put_status(status)
    |> json(%{
      _meta: %{version: @version, response_type: "failure"},
      error: %{code: code, message: message}
    })
  end

  defp matches(text) do
    words =
      text
      |> String.downcase()
      |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
      |> Enum.reject(&(&1 in @stop_words))
      |> Enum.uniq()

    if words == [] do
      []
    else
      {:ok, matches} = Docs.search_matches(Enum.join(words, " "))

      matches
      |> Enum.sort_by(
        fn hit ->
          title = String.downcase(hit.label)
          description = String.downcase(hit.detail)

          {Enum.count(words, &String.contains?(title, &1)),
           Enum.count(words, &String.contains?(description, &1))}
        end,
        :desc
      )
      |> Enum.take(10)
      |> Enum.map(fn hit -> article(hit.label, hit.detail, hit.path) end)
    end
  end

  defp article(name, description, path) do
    %{
      "@context" => "https://schema.org",
      "@type" => "TechArticle",
      "name" => name,
      "description" => description,
      "url" => PublicDocuments.url(path)
    }
  end

  defp accepts_stream?(conn) do
    conn
    |> get_req_header("accept")
    |> Enum.flat_map(&Plug.Conn.Utils.list/1)
    |> Enum.any?(&accepts_event_stream?/1)
  end

  defp accepts_event_stream?(type) do
    with {:ok, "text", "event-stream", params} <- Plug.Conn.Utils.media_type(type),
         {quality, ""} <- Float.parse(Map.get(params, "q", "1")) do
      quality > 0 and quality <= 1
    else
      _ -> false
    end
  end

  defp stream(conn, results) do
    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> send_chunked(200)

    events =
      [{"start", %{_meta: Map.put(@meta, :streaming, true)}}] ++
        Enum.with_index(results, fn item, index -> {"result", %{index: index, item: item}} end) ++
        [{"complete", %{_meta: @meta}}]

    Enum.reduce_while(events, conn, fn {name, data}, conn ->
      case chunk(conn, ["event: ", name, "\ndata: ", Jason.encode_to_iodata!(data), "\n\n"]) do
        {:ok, conn} -> {:cont, conn}
        {:error, _reason} -> {:halt, conn}
      end
    end)
  end
end
