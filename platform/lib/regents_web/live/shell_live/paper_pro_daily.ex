defmodule RegentsWeb.ShellLive.PaperProDaily do
  @moduledoc """
  Paper Pro Daily: research papers by day with ChatGPT's reading of each, newest
  day first, loading more days as the reader scrolls. The feed is read when the
  page opens and again at each UTC midnight while it stays open, and let go when
  the page is left.
  """

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [connected?: 1, stream: 3, stream: 4]

  alias Regents.PaperProDaily.Publication
  alias RegentsWeb.PaperProDaily.{Feed, Reading}

  @page_size 6
  @events ~w(load_more toggle_research_list open_map_paper close_map_paper)

  def handles?(event), do: event in @events

  def init(socket),
    do: socket |> assign(paper_midnight: nil) |> cleared()

  def route(%{assigns: %{live_action: :paper_pro_daily_map}} = socket, %{
        route_id: :paper_pro_daily
      }) do
    socket |> cleared() |> read_map() |> follow_midnight()
  end

  # A direct visit never loads the feed. If the feed is already open, its stream
  # remains mounted while the paper is read so Back can restore the reader's place.
  def route(%{assigns: %{route_params: %{"paper" => anchor}}} = socket, %{
        route_id: :paper_pro_daily
      }) do
    socket
    |> forget_midnight()
    |> assign(paper: Feed.paper!(anchor), paper_topic_map: nil, map_paper: nil)
  end

  def route(socket, %{route_id: :paper_pro_daily}) do
    socket
    |> assign(paper: nil, paper_topic_map: nil, map_paper: nil)
    |> read_feed()
    |> follow_midnight()
  end

  def route(socket, _route_spec), do: socket |> forget_midnight() |> cleared()

  # Midnight on the page: the new day's papers, and the next midnight after them.
  def midnight(%{assigns: %{live_action: :paper_pro_daily_map}} = socket),
    do: socket |> read_map() |> follow_midnight()

  def midnight(%{assigns: %{paper: nil, route_spec: %{route_id: :paper_pro_daily}}} = socket),
    do: socket |> refresh_papers() |> follow_midnight()

  def midnight(socket), do: socket

  def handle_event("load_more", _params, socket) do
    # A scroll event can reach us before the midnight timer. Reset the old offset
    # rather than duplicating or skipping a day when a new day is inserted above it.
    if socket.assigns.publication_date == Date.utc_today(),
      do: show_more(socket),
      else: refresh_papers(socket)
  end

  def handle_event("toggle_research_list", _params, socket),
    do: assign(socket, research_list_expanded?: !socket.assigns.research_list_expanded?)

  def handle_event(
        "open_map_paper",
        %{"id" => id},
        %{assigns: %{live_action: :paper_pro_daily_map, paper_topic_map: %{nodes: nodes}}} =
          socket
      ) do
    case Enum.find(nodes, &(&1.id == id)) do
      nil -> socket
      node -> assign(socket, map_paper: Feed.paper!(node.anchor))
    end
  end

  def handle_event("close_map_paper", _params, socket), do: assign(socket, map_paper: nil)
  def handle_event("open_map_paper", _params, socket), do: socket

  defp read_feed(socket) do
    if socket.assigns.publication_date == Date.utc_today(),
      do: socket,
      else: refresh_papers(socket)
  end

  defp read_map(socket), do: assign(socket, paper_topic_map: Feed.topic_map())

  defp cleared(socket) do
    socket
    |> assign(
      paper: nil,
      research_list_expanded?: false,
      publication_date: nil,
      days: [],
      shown: 0,
      more?: false,
      research_list: [],
      paper_topic_map: nil,
      map_paper: nil
    )
    |> stream(:days, [], reset: true)
  end

  defp refresh_papers(socket) do
    papers = Feed.outline()

    socket
    |> assign(
      publication_date: Date.utc_today(),
      days: papers |> Enum.map(& &1.date) |> Enum.dedup(),
      shown: 0,
      more?: false,
      research_list:
        Enum.map(papers, &%{title: &1.title, date: &1.date, target: Reading.anchor(&1)})
    )
    |> stream(:days, [], reset: true)
    |> show_more()
  end

  # One timer at a time: a page opened again, or a midnight that has just
  # passed, replaces the one before.
  defp follow_midnight(socket) do
    if connected?(socket) do
      socket = forget_midnight(socket)

      timer =
        Process.send_after(
          self(),
          :publication_midnight,
          Publication.milliseconds_until_midnight()
        )

      assign(socket, paper_midnight: timer)
    else
      socket
    end
  end

  defp forget_midnight(%{assigns: %{paper_midnight: nil}} = socket), do: socket

  defp forget_midnight(socket) do
    Process.cancel_timer(socket.assigns.paper_midnight)
    assign(socket, paper_midnight: nil)
  end

  # The next days in the feed, each with all of its papers.
  defp show_more(socket, count \\ @page_size) do
    %{days: days, shown: shown} = socket.assigns
    dates = Enum.slice(days, shown, count)

    socket
    |> stream(:days, Feed.days(dates))
    |> assign(shown: shown + length(dates), more?: shown + length(dates) < length(days))
  end
end
