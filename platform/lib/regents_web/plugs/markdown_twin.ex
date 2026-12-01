defmodule RegentsWeb.Plugs.MarkdownTwin do
  @moduledoc """
  Serves canonical Markdown twins for individual Reading records:

    * `GET /articles/<slug>.md` -> canonical `/articles/<slug>`
    * `GET /paper-pro-daily/<anchor>.md` -> canonical `/paper-pro-daily/<anchor>`

  Every twin response sends `Content-Type: text/markdown; charset=utf-8`,
  `Link: <canonical>; rel="canonical"`, `X-Robots-Tag: noindex`, and an `ETag`
  matching the exact rendered Markdown bytes. Unknown, draft, or future records
  fall through to the router for a standard 404.
  """
  @behaviour Plug

  import Plug.Conn

  alias RegentsWeb.Plugs.LaunchGate
  alias RegentsWeb.{PublicDocuments, PublicResponse}

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{method: method, path_info: [collection, segment]} = conn, _opts)
      when method in ["GET", "HEAD"] and collection in ["articles", "paper-pro-daily"] do
    case strip_md(segment) do
      {:ok, key} ->
        canonical_path = "/#{collection}/#{key}"

        case LaunchGate.document(canonical_path) do
          %{markdown: markdown} ->
            canonical_url = PublicDocuments.url(canonical_path)

            conn
            |> put_resp_header("link", ~s(<#{canonical_url}>; rel="canonical"))
            |> put_resp_header("x-robots-tag", "noindex")
            |> PublicResponse.send_cached("text/markdown", markdown)
            |> halt()

          _missing ->
            conn
        end

      :error ->
        conn
    end
  end

  def call(conn, _opts), do: conn

  defp strip_md(segment) when is_binary(segment) do
    if String.ends_with?(segment, ".md") and byte_size(segment) > 3 do
      {:ok, binary_part(segment, 0, byte_size(segment) - 3)}
    else
      :error
    end
  end
end
