defmodule RegentsWeb.Components.PatchbaySignalArt do
  @moduledoc false
  use Phoenix.Component

  def plate(assigns) do
    ~H"""
    <div class="pb-signal-plate" aria-hidden="true">
      <img
        :for={layer <- ~w(assembly reflection)}
        class={["pb-signal-plate__assembly", layer == "reflection" && "pb-signal-plate__reflection"]}
        src="/images/marketing/patchbay/signal-hero.webp"
        alt=""
        width="1280"
        height="907"
        loading="eager"
        fetchpriority="high"
        draggable="false"
      />
    </div>
    """
  end
end
