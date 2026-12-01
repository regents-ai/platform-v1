defmodule RegentsWeb.Autolaunch.StreamController do
  @moduledoc """
  Streams this node's cached markets and subsequent updates. Every connection starts
  with a filtered snapshot, including reconnects with any Last-Event-ID.
  """
  use RegentsWeb, :controller

  alias Regents.Autolaunch.MarketIntelligence
  alias Regents.Autolaunch.MarketIntelligence.Refresher
  alias RegentsWeb.Autolaunch.ApiError

  @streams RegentsWeb.Autolaunch.OpenStreams
  @topics %{
    "spreads" => {:spreads, "spread"},
    "earn" => {:earn_leaders, "earn"},
    "auctions" => {:auctions, "auction"},
    "covered_calls" => {:covered_calls, "covered_call"}
  }

  def child_spec(_opts), do: Registry.child_spec(keys: :unique, name: @streams)

  def show(conn, params) do
    case filters(params) do
      {:ok, filters} ->
        admit(conn, filters)

      :error ->
        ApiError.send(
          conn,
          400,
          "invalid_request",
          "Invalid market stream filters.",
          "Use topics=spreads,earn,auctions,covered_calls or a subset, a non-negative min_spread_bps, and once=true or false."
        )
    end
  end

  defp filters(params) do
    topics = Map.get(params, "topics", "spreads,earn,auctions,covered_calls")
    minimum = Map.get(params, "min_spread_bps", "0")
    once = Map.get(params, "once", "false")

    with [] <- Map.keys(params) -- ~w(topics min_spread_bps once),
         true <- is_binary(topics) and is_binary(minimum) and once in ["true", "false"],
         selected = String.split(topics, ","),
         true <- Enum.all?(selected, &Map.has_key?(@topics, &1)),
         true <- Regex.match?(~r/\A[0-9]+\z/, minimum) do
      {:ok,
       %{
         markets: Map.values(Map.take(@topics, selected)),
         minimum: String.to_integer(minimum),
         once: once == "true"
       }}
    else
      _invalid -> :error
    end
  end

  defp admit(conn, filters) do
    {:ok, _} = Registry.register(@streams, self(), nil)

    try do
      if Registry.count(@streams) > setting(:max_open, 64) do
        ApiError.send(
          conn,
          503,
          "stream_full",
          "All market streams are in use.",
          "Reconnect shortly."
        )
      else
        stream(conn, filters)
      end
    after
      Registry.unregister(@streams, self())
    end
  end

  defp stream(conn, filters) do
    topic = Refresher.topic()
    :ok = Phoenix.PubSub.subscribe(Regents.PubSub, topic)

    try do
      id = Refresher.next_id()
      initial = MarketIntelligence.snapshot(live?: false)

      conn =
        conn
        |> put_resp_content_type("text/event-stream")
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("x-accel-buffering", "no")
        |> send_chunked(200)

      case chunk(conn, frame(id, "snapshot", select_snapshot(initial, filters))) do
        {:ok, conn} when filters.once -> conn
        {:ok, conn} -> listen(conn, filters, id)
        {:error, _closed} -> conn
      end
    after
      Phoenix.PubSub.unsubscribe(Regents.PubSub, topic)
      flush()
    end
  end

  defp listen(conn, filters, id) do
    {:ok, timer} = :timer.send_interval(setting(:keep_alive_ms, 15_000), :autolaunch_keep_alive)

    try do
      loop(conn, filters, id)
    after
      :timer.cancel(timer)
    end
  end

  defp loop(conn, filters, last_id) do
    receive do
      {:autolaunch_stream, %{id: id, kind: kind, data: data}} when id > last_id ->
        case select_event(kind, data, filters) do
          nil -> loop(conn, filters, last_id)
          data -> continue(conn, frame(id, kind, data), filters, id)
        end

      {:autolaunch_stream, _older} ->
        loop(conn, filters, last_id)

      :autolaunch_keep_alive ->
        continue(conn, ": keep-alive\n\n", filters, last_id)
    end
  end

  defp continue(conn, bytes, filters, id) do
    case chunk(conn, bytes) do
      {:ok, conn} -> loop(conn, filters, id)
      {:error, _closed} -> conn
    end
  end

  defp select_event("snapshot", snapshot, filters), do: select_snapshot(snapshot, filters)

  defp select_event(kind, row, filters) do
    if List.keymember?(filters.markets, kind, 1) and matches?(kind, row, filters.minimum), do: row
  end

  defp select_snapshot(snapshot, filters) do
    Enum.reduce(filters.markets, Map.take(snapshot, [:observed_at]), fn {key, kind}, result ->
      rows = Enum.filter(Map.get(snapshot, key, []), &matches?(kind, &1, filters.minimum))
      Map.put(result, key, rows)
    end)
  end

  defp matches?("spread", row, minimum), do: abs(row.spread_bps) >= minimum
  defp matches?(_kind, _row, _minimum), do: true

  defp frame(id, kind, data),
    do: [
      "id: ",
      Integer.to_string(id),
      "\nevent: ",
      kind,
      "\ndata: ",
      Jason.encode_to_iodata!(data),
      "\n\n"
    ]

  defp flush do
    receive do
      {:autolaunch_stream, _event} -> flush()
      :autolaunch_keep_alive -> flush()
    after
      0 -> :ok
    end
  end

  defp setting(key, default),
    do: :regents |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
end
