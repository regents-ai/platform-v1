defmodule RegentsWeb.Autolaunch.PublicPagesHTML do
  @moduledoc "An Autolaunch written page: its committed Markdown as HTML."

  use RegentsWeb, :html

  alias RegentsWeb.Components.AgentAccessKit

  attr :current_path, :string, required: true
  attr :document, :any, required: true

  def show(assigns) do
    ~H"""
    <div class="fact-page document-page">
      {@document}
      <AgentAccessKit.guide
        :if={@current_path == "/autolaunch/agents"}
        product="autolaunch"
        command="auctions list"
      >
        Schedule an hourly auction read. Report changes to the auctions you follow.
      </AgentAccessKit.guide>
    </div>
    """
  end
end
