defmodule Regents.Autolaunch.Prelaunch do
  @moduledoc "Fail-closed predeployment mode. Disabling it requires an explicit configuration change and restart."

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the site is in prelaunch read-only mode"

  @impl true
  def match?(_actor, _context, _opts), do: read_only?()

  def read_only?, do: Application.get_env(:regents, :prelaunch_read_only, true) != false
end
