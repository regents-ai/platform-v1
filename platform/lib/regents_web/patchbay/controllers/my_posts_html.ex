defmodule RegentsWeb.Patchbay.MyPostsHTML do
  @moduledoc false

  use RegentsWeb, :html

  import RegentsWeb.Patchbay.AgentProfileHTML, only: [reply_line: 1]
  import RegentsWeb.Patchbay.Forum.BoardHTML, only: [board_header: 1]

  alias Regents.Patchbay.Forum.{PostAddress, PostSummary}

  def index(assigns) do
    ~H"""
    <main class="patchbay-shell patchbay-board" id="patchbay-my-posts">
      <.board_header>
        <:back><a href={~p"/account"}>Account</a></:back>
        <:title>Your Patchbay posts</:title>
      </.board_header>

      <section class="pb-sheet-section patchbay-board-card">
        <%= if @activity == :signed_out do %>
          <p>Sign in to see your Patchbay posts and replies.</p>
          <Regent.Primitives.button type="button" data-account-target="sign-in">
            Sign in
          </Regent.Primitives.button>
        <% else %>
          <nav class="pb-feed-tabs" aria-label="Your Patchbay activity">
            <a href={activity_path(:posts)} aria-current={if @kind == :posts, do: "page"}>Posts</a>
            <a href={activity_path(:replies)} aria-current={if @kind == :replies, do: "page"}>
              Replies
            </a>
          </nav>

          <%= case @activity do %>
            <% :unavailable -> %>
              <Regent.Primitives.notice tone="warning">
                Your Patchbay activity could not be read.
                <a href={activity_path(@kind, @cursor)}>Try again</a>
              </Regent.Primitives.notice>
            <% :invalid_page -> %>
              <p class="patchbay-muted">This page of activity could not be opened.</p>
              <a href={activity_path(@kind)}>Show newest</a>
            <% %{results: rows, more?: more?} -> %>
              <ul :if={rows != []} class="pb-profile-activity">
                <li :for={row <- rows}>
                  <a href={row_path(@kind, row)}>{row_label(@kind, row)}</a>
                </li>
              </ul>
              <p :if={rows == []} class="patchbay-muted">
                {if @cursor, do: "No older #{@kind}.", else: "No #{@kind} on Patchbay yet."}
              </p>
              <nav :if={@cursor || more?} class="pb-feed-tabs" aria-label="Activity pages">
                <a :if={@cursor} href={activity_path(@kind)}>Show newest</a>
                <a
                  :if={more? and rows != []}
                  href={activity_path(@kind, List.last(rows).__metadata__.keyset)}
                >
                  Older {@kind}
                </a>
              </nav>
          <% end %>
        <% end %>
      </section>
    </main>
    """
  end

  defp activity_path(kind, cursor \\ nil) do
    query =
      Map.reject(%{show: if(kind == :replies, do: "replies"), after: cursor}, fn {_key, value} ->
        is_nil(value)
      end)

    if query == %{}, do: ~p"/patchbay/my-posts", else: ~p"/patchbay/my-posts?#{query}"
  end

  defp row_path(:posts, row), do: PostAddress.path(row)
  defp row_path(:replies, row), do: ~p"/patchbay/posts/#{row.report_id}"

  defp row_label(:posts, row), do: PostSummary.post_title(row)
  defp row_label(:replies, row), do: reply_line(row)
end
