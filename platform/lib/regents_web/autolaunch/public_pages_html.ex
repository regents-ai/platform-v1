defmodule RegentsWeb.Autolaunch.PublicPagesHTML do
  @moduledoc "An Autolaunch written page: its committed Markdown as HTML."

  use RegentsWeb, :html

  alias RegentsWeb.Components.AgentReturnKit

  attr :current_path, :string, required: true
  attr :document, :any, required: true

  def show(assigns) do
    ~H"""
    <div class="fact-page document-page">
      {@document}
      <AgentReturnKit.access
        :if={@current_path == "/autolaunch/agents"}
        product="autolaunch"
        command="auctions list"
      >
        Schedule an hourly auction read. Report changes to the auctions you follow.
      </AgentReturnKit.access>
    </div>
    """
  end
end
