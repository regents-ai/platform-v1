defmodule Regents.Techtree.Watchdog.Route.Resume do
  @moduledoc """
  Turns a paused route back on, but only under a proven host, so a route can
  never be active while its host is unproven.
  """

  use Ash.Resource.Change

  alias Regents.Techtree.Watchdog

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      # The update policy has already proven the actor owns this route, and so
      # its host; locking the host FOR SHARE only to read its proof state is not
      # a second access decision, so it is read without re-authorizing while
      # blocking a concurrent ownership revocation under READ COMMITTED.
      case Watchdog.get_host(changeset.data.host_id,
             authorize?: false,
             query: [lock: "FOR SHARE"]
           ) do
        {:ok, %{ownership_state: :verified}} ->
          Ash.Changeset.force_change_attribute(changeset, :state, :active)

        _unverified_host ->
          Ash.Changeset.add_error(changeset,
            field: :state,
            message: "Prove the site is yours first, then turn this address on."
          )
      end
    end)
  end
end
