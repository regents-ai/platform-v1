defmodule RegentsWeb.Plugs.ResearchMapMarkdown do
  @moduledoc "Serves current Research Map results as Markdown within the public browser routes."
  @behaviour Plug

  import Plug.Conn

  alias RegentsWeb.PaperProDaily.Discovery
  alias RegentsWeb.PublicResponse

  @map_path "/paper-pro-daily/map"
  @twin_path @map_path <> ".md"
  @formats [{"html", "text", "html"}, {"md", "text", "markdown"}]

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{method: method, request_path: path} = conn, _opts)
      when method in ["GET", "HEAD"] and path in [@map_path, @twin_path] do
    if path == @twin_path or
         RegentAgentAccess.negotiate(get_req_header(conn, "accept"), @formats) == "md" do
      markdown(conn)
    else
      conn
    end
  end

  def call(conn, _opts), do: conn

  defp markdown(conn) do
    conn = fetch_query_params(conn)

    case Discovery.filters(conn.query_params) do
      {:ok, filters} ->
        text = filters |> Discovery.explore() |> Discovery.markdown()

        conn
        |> register_before_send(&put_resp_header(&1, "cache-control", "public, no-cache"))
        |> PublicResponse.markdown_twin(@map_path, text)
        |> halt()

      {:error, :invalid_filters} ->
        conn
        |> put_resp_content_type("text/markdown")
        |> send_resp(
          400,
          "# Invalid research filters\n\nSee the [Reading API guide](/docs/reading).\n"
        )
        |> halt()
    end
  end
end
