defmodule RegentAgentAccess.Plug do
  @moduledoc """
  Serves a product's explicitly public documents as Markdown at the same
  address as their HTML page, and chooses the format of error responses.

  Place it in the endpoint just before the router:

      plug RegentAgentAccess.Plug,
        documents: &MyAppWeb.PublicDocuments.document/1,
        guide: "/llms.txt"

  Options:

    * `:documents` - a function from a request path to `%{markdown: binary}` for
      a public document, or `nil` for every other address. The product owns this
      list. Only database-free, public content belongs in it; anything else
      falls through to the router with its real actors, policies and gates.
    * `:guide` - the path named in the refusal sent when a public document is
      asked for in a format it does not have.
    * `:json_prefixes` - first path segments whose errors are always JSON,
      whatever the `Accept` header says. Defaults to `["api"]`.

  Every response gains `Accept` in its `Vary` header. The plug never opens a
  route: an address that is not a public document passes through untouched,
  apart from the error format recorded for Phoenix's `render_errors`.
  """
  @behaviour Plug

  import Plug.Conn

  @document_formats [{"html", "text", "html"}, {"md", "text", "markdown"}]
  @error_formats @document_formats ++ [{"json", "application", "json"}]

  @impl Plug
  def init(opts) do
    %{
      documents: Keyword.fetch!(opts, :documents),
      guide: Keyword.fetch!(opts, :guide),
      json_prefixes: Keyword.get(opts, :json_prefixes, ["api"])
    }
  end

  @impl Plug
  def call(conn, %{documents: documents} = opts) do
    conn =
      conn
      |> register_before_send(&vary_and_etag/1)
      |> put_private(:phoenix_format, error_format(conn, opts))

    if conn.method in ["GET", "HEAD"] do
      case negotiate(conn, @document_formats) do
        "html" ->
          conn

        format ->
          case documents.(conn.request_path) do
            %{markdown: markdown} -> public_document(conn, format, markdown, opts)
            _ -> conn
          end
      end
    else
      conn
    end
  end

  defp error_format(%Plug.Conn{path_info: [prefix | _]} = conn, %{json_prefixes: prefixes}) do
    if prefix in prefixes, do: "json", else: negotiate(conn, @error_formats) || "html"
  end

  defp error_format(conn, _opts), do: negotiate(conn, @error_formats) || "html"

  defp public_document(conn, "md", markdown, _opts) do
    etag = variant_etag("md", markdown)

    conn =
      conn
      |> Phoenix.Controller.put_secure_browser_headers()
      |> put_resp_header("etag", etag)

    if if_none_match_matches?(conn, etag) do
      conn
      |> send_resp(304, "")
      |> halt()
    else
      conn
      |> put_resp_content_type("text/markdown")
      |> send_resp(200, markdown)
      |> halt()
    end
  end

  defp public_document(conn, nil, _markdown, %{guide: guide}) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(
      406,
      "This document is available as text/html or text/markdown. See #{guide}.\n"
    )
    |> halt()
  end

  defp negotiate(conn, formats),
    do: conn |> get_req_header("accept") |> RegentAgentAccess.negotiate(formats)

  defp vary_and_etag(conn) do
    conn
    |> put_resp_header(
      "vary",
      conn |> get_resp_header("vary") |> RegentAgentAccess.merge_vary()
    )
    |> maybe_put_variant_etag()
  end

  defp maybe_put_variant_etag(%Plug.Conn{method: method, status: 200} = conn)
       when method in ["GET", "HEAD"] do
    if get_resp_header(conn, "etag") == [] do
      case variant_prefix(get_resp_header(conn, "content-type")) do
        nil ->
          conn

        prefix ->
          body = IO.iodata_to_binary(conn.resp_body || "")
          put_resp_header(conn, "etag", variant_etag(prefix, body))
      end
    else
      conn
    end
  end

  defp maybe_put_variant_etag(conn), do: conn

  defp variant_prefix(["text/html" <> _ | _]), do: "html"
  defp variant_prefix(["text/markdown" <> _ | _]), do: "md"
  defp variant_prefix(_), do: nil

  defp variant_etag(prefix, body) do
    digest =
      :sha256
      |> :crypto.hash(body)
      |> Base.encode16(case: :lower)
      |> binary_part(0, 16)

    ~s(W/"#{prefix}-#{digest}")
  end

  defp if_none_match_matches?(conn, etag) do
    bare = String.replace_prefix(etag, "W/", "")

    conn
    |> get_req_header("if-none-match")
    |> Enum.flat_map(&Plug.Conn.Utils.list/1)
    |> Enum.any?(&(&1 == "*" or String.replace_prefix(&1, "W/", "") == bare))
  end
end
