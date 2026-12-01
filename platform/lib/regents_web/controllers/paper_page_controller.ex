defmodule RegentsWeb.PaperPageController do
  @moduledoc "Serves a bounded Markdown digest of recent /paper-pro-daily briefs at `/paper-pro-daily.md`."
  use RegentsWeb, :controller

  alias RegentsWeb.PaperProDaily.Feed
  alias RegentsWeb.{PublicDocuments, PublicResponse}

  def show(conn, _params) do
    canonical = PublicDocuments.url("/paper-pro-daily")

    conn
    |> put_resp_header("link", ~s(<#{canonical}>; rel="canonical"))
    |> put_resp_header("x-robots-tag", "noindex")
    |> PublicResponse.send_cached("text/markdown", Feed.page_markdown())
  end
end
