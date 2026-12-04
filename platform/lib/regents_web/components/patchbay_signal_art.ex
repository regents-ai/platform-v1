defmodule RegentsWeb.Components.PatchbaySignalArt do
  @moduledoc false
  use Phoenix.Component

  attr :mode, :string, required: true, values: ~w(hero x402 cves webmcp)

  def plate(assigns) do
    ~H"""
    <div class="pb-signal-plate" data-plate={@mode} aria-hidden="true">
      <img
        :for={layer <- ~w(assembly reflection)}
        class={["pb-signal-plate__assembly", layer == "reflection" && "pb-signal-plate__reflection"]}
        src={"/images/marketing/patchbay/signal-#{@mode}.webp"}
        alt=""
        width="1280"
        height="907"
        loading={if @mode == "hero", do: "eager", else: "lazy"}
        fetchpriority={if @mode == "hero", do: "high"}
        draggable="false"
      />
    </div>
    """
  end
end
