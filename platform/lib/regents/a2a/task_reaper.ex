defmodule Regents.A2A.TaskReaper do
  @moduledoc """
  Periodic TTL and capacity reaper for ETS-backed `Regents.A2A.Task` records.
  Evicts tasks older than 2 hours and trims the oldest entries if the store
  exceeds 2,000 tasks so memory stays strictly bounded.
  """

  use GenServer

  alias Regents.A2A
  alias Regents.Account.Actors.System, as: SystemActor

  @sweep_interval_ms :timer.minutes(5)
  @ttl_seconds 7_200
  @max_tasks 2_000

  @doc false
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Triggers an immediate sweep (used in tests and operational checks)."
  @spec sweep() :: :ok
  def sweep do
    actor = %SystemActor{}
    cutoff = DateTime.add(DateTime.utc_now(), -@ttl_seconds, :second)

    case A2A.list_all_tasks(actor: actor) do
      {:ok, tasks} ->
        {expired, fresh} =
          Enum.split_with(tasks, fn task ->
            stamp = task.updated_at || task.inserted_at
            DateTime.compare(stamp, cutoff) == :lt
          end)

        overflow =
          fresh
          |> Enum.sort_by(&(&1.updated_at || &1.inserted_at), {:desc, DateTime})
          |> Enum.drop(@max_tasks)

        Enum.each(expired ++ overflow, fn task ->
          _ = A2A.delete_task(task, actor: actor)
        end)

        :ok

      {:error, _reason} ->
        :ok
    end
  end

  @impl true
  def init(_opts) do
    schedule_sweep()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep()
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_interval_ms)
end
