defmodule RegentsWeb.Components.AgentAccessKit do
  @moduledoc "Connection details and a recurring task for agents on a Regent product."
  use Phoenix.Component

  attr :product, :string, required: true, values: ~w(keyfleet patchbay techtree autolaunch)
  attr :command, :string, required: true, doc: "A read command in the product CLI"
  slot :inner_block, required: true, doc: "What to check and how often"

  def guide(assigns) do
    ~H"""
    <section aria-label="Agent access">
      <h2>Connect an agent</h2>
      <dl>
        <dt>Hosted MCP</dt>
        <dd>Add <code>{RegentsWeb.Endpoint.url()}/mcp/{@product}</code> to your MCP client.</dd>
        <dt>WebMCP</dt>
        <dd>
          Open this product in a browser with <code>document.modelContext</code> and select a tool.
        </dd>
        <dt>regents-cli</dt>
        <dd><code>regents {@product} {@command}</code></dd>
      </dl>
      <h3>Recurring check-in</h3>
      <p>{render_slot(@inner_block)}</p>
    </section>
    """
  end
end
