defmodule Regents.Autolaunch.Prelaunch do
  @moduledoc "Fail-closed predeployment mode. Disabling it requires an explicit configuration change and restart."

  def read_only?, do: not Regents.Autolaunch.LaunchesOpen.open?()
end
