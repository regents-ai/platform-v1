defmodule Regents.Keyfleet.Fleets.Cache do
  @moduledoc """
  Short-lived ETS read cache for `Regents.Keyfleet.Fleets` records and the
  public catalog, so rendering pages that build hundreds of fleet/key links
  does not issue hundreds of identical database queries per request.

  Only persisted fleet records and non-empty public catalog lists are cached
  (never unknown ids), bounded by the number of rows in `keyfleet_app.fleets`.
  Any fleet write clears the affected entry and catalog immediately on this
  node and broadcasts invalidation over `Regents.PubSub` for peer nodes.
  Set `config :regents, :fleets_cache_ttl_ms, 0` to bypass caching (used in
  sandboxed tests).
  """
  use GenServer

  @table __MODULE__
  @topic "keyfleet:fleets_cache"
  @default_ttl_ms 30_000

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Reads `fleet_id` from ETS when fresh, otherwise runs `loader` and caches persisted records."
  def fetch_fleet(fleet_id, loader) when is_binary(fleet_id) and is_function(loader, 0) do
    case ttl_ms() do
      ttl when ttl > 0 ->
        if table_ready?() do
          read_or_load_fleet(fleet_id, loader, ttl)
        else
          loader.()
        end

      _disabled ->
        loader.()
    end
  end

  @doc "Reads the public fleet rows from ETS when fresh, otherwise runs `loader` and caches non-empty lists."
  def fetch_catalog(loader) when is_function(loader, 0) do
    case ttl_ms() do
      ttl when ttl > 0 ->
        if table_ready?() do
          read_or_load_catalog(loader, ttl)
        else
          loader.()
        end

      _disabled ->
        loader.()
    end
  end

  @doc "Clears `fleet_id` and the public catalog immediately on this node and notifies peers."
  def invalidate(fleet_id) when is_binary(fleet_id) do
    delete_fleet(fleet_id)
    broadcast({:invalidate_fleet, fleet_id})
    :ok
  end

  @doc "Clears every cached fleet entry on this node and notifies peers."
  def invalidate_all do
    delete_all()
    broadcast(:invalidate_all)
    :ok
  end

  @impl GenServer
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ok = Phoenix.PubSub.subscribe(Regents.PubSub, @topic)
    {:ok, nil}
  end

  @impl GenServer
  def handle_info({:invalidate_fleet, fleet_id}, state) do
    delete_fleet(fleet_id)
    {:noreply, state}
  end

  def handle_info(:invalidate_all, state) do
    delete_all()
    {:noreply, state}
  end

  defp read_or_load_fleet(fleet_id, loader, ttl) do
    case :ets.lookup(@table, {:fleet, fleet_id}) do
      [{_key, until, fleet}] ->
        if until > now(), do: fleet, else: load_fleet(fleet_id, loader, ttl)

      [] ->
        load_fleet(fleet_id, loader, ttl)
    end
  end

  defp load_fleet(fleet_id, loader, ttl) do
    case loader.() do
      %{__struct__: _, id: ^fleet_id} = fleet ->
        :ets.insert(@table, {{:fleet, fleet_id}, now() + ttl, fleet})
        fleet

      other ->
        other
    end
  end

  defp read_or_load_catalog(loader, ttl) do
    case :ets.lookup(@table, :public_catalog) do
      [{:public_catalog, until, rows}] ->
        if until > now(), do: rows, else: load_catalog(loader, ttl)

      [] ->
        load_catalog(loader, ttl)
    end
  end

  defp load_catalog(loader, ttl) do
    case loader.() do
      [_ | _] = rows ->
        :ets.insert(@table, {:public_catalog, now() + ttl, rows})
        rows

      other ->
        other
    end
  end

  defp delete_fleet(fleet_id) do
    if table_ready?() do
      :ets.delete(@table, {:fleet, fleet_id})
      :ets.delete(@table, :public_catalog)
    end
  end

  defp delete_all do
    if table_ready?(), do: :ets.delete_all_objects(@table)
  end

  defp broadcast(message) do
    if Process.whereis(Regents.PubSub) != nil do
      Phoenix.PubSub.broadcast(Regents.PubSub, @topic, message)
    end
  end

  defp table_ready?, do: :ets.whereis(@table) != :undefined
  defp ttl_ms, do: Application.get_env(:regents, :fleets_cache_ttl_ms, @default_ttl_ms)
  defp now, do: System.monotonic_time(:millisecond)
end
