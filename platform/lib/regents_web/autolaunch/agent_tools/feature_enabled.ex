defmodule RegentsWeb.Autolaunch.AgentTools.FeatureEnabled do
  @moduledoc """
  Policy check holding while a named Autolaunch feature switch is enabled on this
  site, so hosted MCP (`tools/list` and `tools/call`) hides disabled feature tools
  just as the HTTP routes and browser manifest do.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(opts), do: "Autolaunch feature #{Keyword.fetch!(opts, :feature)} is enabled"

  @impl true
  def match?(_actor, _context, opts) do
    case Keyword.fetch!(opts, :feature) do
      :trade -> Regents.Autolaunch.Trade.Catalog.enabled?()
      :exposure -> Regents.Autolaunch.Exposure.Deployment.enabled?()
      :agent_bids -> Regents.Autolaunch.AgentBid.enabled?()
      :agent_robinhood_bids -> Regents.Autolaunch.AgentRobinhoodBid.enabled?()
      :agent_launches -> Regents.Autolaunch.AgentLaunch.enabled?()
      :agent_finish -> Regents.Autolaunch.AgentFinish.enabled?()
      :agent_staking -> Regents.Autolaunch.AgentStake.enabled?()
    end
  end
end
