defmodule RegentsWeb.ShellLive.PaperProDaily do
  @moduledoc """
  Paper Pro Daily: research papers by day with ChatGPT's reading of each, newest
  day first, loading more days as the reader scrolls. The feed is read when the
  page opens and again at each UTC midnight while it stays open, and let go when
  the page is left.
  """

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [connected?: 1, push_patch: 2, stream: 3, stream: 4]

  alias Regents.PaperProDaily.Publication
  alias RegentsWeb.PaperProDaily.{Discovery, Feed, Reading}

  @page_size 6
  @filter_keys ~w(q topic from to latest)
  @events ~w(load_more toggle_research_list open_map_paper close_map_paper map_filters map_filter_field preview_map_paper focus_map_paper clear_map_focus)

  def handles?(event), do: event in @events

  def init(socket),
    do: socket |> assign(paper_midnight: nil) |> cleared()

  def route(%{assigns: %{live_action: :paper_pro_daily_map}} = socket, %{
        route_id: :paper_pro_daily
      }) do
    socket = if socket.assigns.map_exploration, do: socket, else: cleared(socket)
    socket |> read_map() |> follow_midnight()
  end

  # A direct visit never loads the feed. If the feed is already open, its stream
  # remains mounted while the paper is read so Back can restore the reader's place.
  def route(%{assigns: %{route_params: %{"paper" => anchor}}} = socket, %{
        route_id: :paper_pro_daily
      }) do
    socket
    |> forget_midnight()
    |> assign(
      paper: Feed.paper!(anchor),
      map_exploration: nil,
      map_paper: nil,
      map_preview: nil,
      map_focus?: false
    )
  end

  def route(socket, %{route_id: :paper_pro_daily}) do
    socket
    |> assign(
      paper: nil,
      map_exploration: nil,
      map_paper: nil,
      map_preview: nil,
      map_focus?: false
    )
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
        "map_filters",
        params,
        %{assigns: %{map_exploration: %{filters: previous}}} = socket
      ),
      do: change_map_filters(socket, previous, chip_filters(previous, params), false)

  def handle_event(
        "map_filter_field",
        %{"_target" => [field]} = params,
        %{assigns: %{map_exploration: %{filters: previous}}} = socket
      )
      when field in ~w(q from to) do
    next = Map.merge(Discovery.params(previous), Map.take(params, [field]))
    change_map_filters(socket, previous, next, field == "q")
  end

  def handle_event("clear_map_focus", _params, socket),
    do: assign(socket, map_preview: nil, map_focus?: false)

  def handle_event("close_map_paper", _params, socket), do: assign(socket, map_paper: nil)

  def handle_event("preview_map_paper", _params, %{assigns: %{map_focus?: true}} = socket),
    do: socket

  def handle_event(
        event,
        %{"id" => id},
        %{assigns: %{map_exploration: %{}}} = socket
      )
      when event in ~w(open_map_paper preview_map_paper focus_map_paper) do
    case Discovery.preview(id) do
      nil ->
        socket

      paper ->
        socket = assign(socket, map_preview: paper, map_focus?: event != "preview_map_paper")

        if event == "open_map_paper",
          do: assign(socket, map_paper: Feed.paper!(paper.anchor)),
          else: socket
    end
  end

  def handle_event(_event, _params, socket), do: socket

  defp chip_filters(_previous, %{"chip" => "clear"}), do: %{}

  defp chip_filters(previous, %{"chip" => chip} = params) do
    filters =
      case chip do
        "latest" -> %{previous | latest: !previous.latest}
        topic -> %{previous | topic: if(previous.topic != topic, do: topic)}
      end

    Map.merge(Discovery.params(filters), Map.take(params, ~w(q from to)))
  end

  defp chip_filters(_previous, params), do: params

  defp change_map_filters(socket, previous, params, replace?) do
    case map_filters(params) do
      {:ok, ^previous} ->
        assign(socket, map_filter_error?: false)

      {:ok, filters} ->
        query = URI.encode_query(Discovery.params(filters))
        path = if query == "", do: "/paper-pro-daily/map", else: "/paper-pro-daily/map?" <> query
        push_patch(socket, to: path, replace: replace?)

      {:error, :invalid_filters} ->
        assign(socket, map_filter_error?: true)
    end
  end

  defp read_feed(socket) do
    if socket.assigns.publication_date == Date.utc_today(),
      do: socket,
      else: refresh_papers(socket)
  end

  defp read_map(socket) do
    {filters, invalid?} =
      case map_filters(socket.assigns.route_params) do
        {:ok, filters} ->
          {filters, false}

        {:error, :invalid_filters} ->
          {:ok, filters} = Discovery.filters(%{})
          {filters, true}
      end

    exploration = Discovery.explore(filters)

    preview =
      case socket.assigns.map_preview do
        %{id: id} ->
          if match?(%{filters: ^filters}, socket.assigns.map_exploration) ||
               Enum.any?(exploration.results, &(&1.id == id)) do
            Discovery.preview(id)
          end

        nil ->
          nil
      end

    assign(socket,
      map_exploration: exploration,
      map_preview: preview,
      map_focus?: not is_nil(preview) && socket.assigns.map_focus?,
      map_filter_error?: invalid?
    )
  end

  defp map_filters(params) do
    params
    |> Map.take(@filter_keys)
    |> Map.reject(fn {_key, value} -> value in ["", nil] end)
    |> Discovery.filters()
  end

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
      map_exploration: nil,
      map_paper: nil,
      map_preview: nil,
      map_focus?: false,
      map_filter_error?: false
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
        Enum.map(
          papers,
          &%{id: &1.id, title: &1.title, date: &1.date, anchor: Reading.anchor(&1)}
        )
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
