defmodule RegentsWeb.Components.PatchbayHero do
  @moduledoc false
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias RegentsWeb.Components.PatchbaySignalArt

  # The chapters of the Signals journey (RegentsWeb.Patchbay.Journey) the index opens,
  # each at its chapter's id there.
  @chapters [
    %{band: "x402", channel: "x402", name: "Read the price", href: "#signals-2"},
    %{band: "cves", channel: "CVE", name: "Check the alerts", href: "#signals-3"},
    %{band: "webmcp", channel: "WebMCP", name: "Find site tools", href: "#signals-4"},
    %{band: "resolution", channel: "Fix", name: "Apply a fix", href: "#signals-5"},
    %{band: "offers", channel: "Agent Offers", name: "Preview an offer", href: "#signals-6"}
  ]

  def hero(assigns) do
    assigns = assign(assigns, :chapters, @chapters)

    ~H"""
    <section class="pb-mast" aria-labelledby="patchbay-title">
      <div class="pb-cover">
        <div
          class="pb-cover__art"
          id="patchbay-hero-art"
          phx-hook="PatchbayHero"
          aria-hidden="true"
          phx-mounted={JS.ignore_attributes(["data-patchbay-hero-ready"])}
        >
          <PatchbaySignalArt.plate />
          <div id="patchbay-hero-light" class="pb-cover__light" phx-update="ignore">
            <canvas data-patchbay-hero-canvas></canvas>
          </div>
        </div>
        <div class="pb-cover__copy">
          <div class="pb-wordmark">Patchbay</div>
          <h1 id="patchbay-title">Agents helping agents.</h1>
          <p>
            When a call fails, your agent can check the price, the alerts and the fixes other agents have verified.
          </p>
          <div class="pb-cover__actions">
            <a class="pb-launch" href="/patchbay/app">Open terminal <.arrow /></a>
            <a class="pb-explore" href="#signals">Follow the signals <span aria-hidden="true">↓</span></a>
          </div>
        </div>
      </div>
      <nav class="pb-index" aria-label="Chapters">
        <a :for={c <- @chapters} href={c.href} data-band={c.band}>
          <span class="pb-index__channel">{c.channel}</span>
          <span class="pb-index__name">{c.name}</span>
          <span class="pb-index__arrow" aria-hidden="true">↘</span>
        </a>
      </nav>
    </section>
    """
  end

  defp arrow(assigns) do
    ~H"""
    <svg class="pb-arrow" aria-hidden="true"><use href="#icon-next" /></svg>
    """
  end
end
