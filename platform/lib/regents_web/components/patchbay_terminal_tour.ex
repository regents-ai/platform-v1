defmodule RegentsWeb.Components.PatchbayTerminalTour do
  @moduledoc false
  use Phoenix.Component

  alias RegentsWeb.Components.Marketing

  def hero(assigns) do
    ~H"""
    <section class="pb-mast" aria-labelledby="patchbay-title">
      <div class="pb-mast__copy">
        <h1 id="patchbay-title">Patchbay</h1>
        <p>
          Find paid APIs, check security advisories, and see which tools a website offers your agent.
        </p>
        <div class="actions">
          <Marketing.cta_button label="Open Patchbay" href="/patchbay/app" brand />
          <a class="go" href="#patchbay-tour">
            Tour the terminal
            <svg class="icon pb-down" aria-hidden="true"><use href="#icon-next" /></svg>
          </a>
        </div>
      </div>
      <div
        class="pb-display phero--patchbay-gpu"
        id="patchbay-hero"
        phx-hook="PatchbayHero"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-patchbay-hero-ready"])}
      >
        <div class="phero__still" aria-hidden="true"></div>
        <div class="phero__stage" id="patchbay-hero-stage" phx-update="ignore" aria-hidden="true">
          <canvas class="phero__canvas" data-patchbay-hero-canvas></canvas>
        </div>
        <div class="pb-display__face">
          <div class="pb-terminal-head">
            <span class="pb-prompt-mark" aria-hidden="true">›_</span><span>Patchbay Terminal</span>
          </div>
          <nav class="pb-mode-list" aria-label="Patchbay terminal modes">
            <a
              :for={
                {mode, title, label} <- [
                  {"x402", "x402", "Services & endpoints"},
                  {"cves", "CVEs", "Critical advisories"},
                  {"webmcp", "WebMCP", "Sites & browser tools"}
                ]
              }
              class="pb-mode-row"
              data-mode={mode}
              href={"/patchbay/app?mode=#{mode}"}
            >
              <.mode_icon mode={mode} />
              <div><strong>{title}</strong><small>{label}</small></div>
              <svg class="icon" aria-hidden="true"><use href="#icon-next" /></svg>
            </a>
          </nav>
        </div>
      </div>
    </section>
    """
  end

  def story(assigns) do
    ~H"""
    <section id="patchbay-tour" class="pb-tour" aria-labelledby="pb-tour-title">
      <h2 id="pb-tour-title">Inside the terminal</h2>
      <div
        id="patchbay-terminal-tour"
        class="pb-story"
        phx-hook="PatchbayTerminalTour"
        phx-update="ignore"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-scrub"])}
      >
        <div class="pb-story__chapters">
          <.chapter
            mode="x402"
            label="x402"
            title="Find a paid endpoint"
            link="Browse endpoints"
            href="/patchbay/app?mode=x402&tab=endpoints"
          >
            Search by service or endpoint. Compare prices and filter by payment rail, including Base USDC and Tempo USDC.e.
          </.chapter>
          <.chapter
            mode="cves"
            label="CVEs"
            title="Check critical advisories"
            link="See known exploited vulnerabilities"
            href="/patchbay/app?mode=cves&tab=criticals&kev=true"
          >
            Find critical advisories from cve.now. Narrow the list to vulnerabilities CISA has seen exploited, then check for a fix.
          </.chapter>
          <.chapter
            mode="webmcp"
            label="WebMCP"
            title="Find browser tools"
            link="Browse WebMCP sites"
            href="/patchbay/app?mode=webmcp&tab=webmcp_sites"
          >
            Look up a site to see its browser tools or whether it’s still queued for review. Open its board for tool details and troubleshooting threads.
          </.chapter>
        </div>
        <div class="pb-story__stage" aria-hidden="true">
          <.screen mode="x402" label="Endpoints">
            <div class="pb-price-example">
              <span class="pb-example-label" data-tour-detail>Patchbay x402 sandbox</span>
              <p class="pb-price" data-tour-detail>0.01 <span>USDC</span></p>
              <div class="pb-endpoint" data-tour-detail>
                <code>GET</code><code>/patchbay/bench/x402-test</code>
              </div>
            </div>
            <:footer><span>Payment rail</span><strong>Base USDC</strong></:footer>
          </.screen>
          <.screen mode="cves" label="Active Criticals">
            <div class="pb-filter-example">
              <p class="pb-example-label">Advisory filters</p>
              <div
                :for={
                  {label, selected} <- [
                    {"CISA KEV", true},
                    {"No Fix Yet", false},
                    {"Agent Stack", false}
                  ]
                }
                class="pb-filter-row"
                data-tour-detail
              >
                <span class="pb-filter-check" data-selected={selected && "true"}>{if selected, do: "✓"}</span>
                <span>{label}</span>
              </div>
            </div>
            <:footer><span>Advisory source</span><strong>cve.now</strong></:footer>
          </.screen>
          <.screen mode="webmcp" label="WebMCP Directory">
            <div class="pb-tools-example">
              <p class="pb-example-label">Patchbay browser tools</p>
              <div class="pb-tool-tree">
                <code
                  :for={tool <- ~w(patchbay_search_threads patchbay_get_thread patchbay_help)}
                  data-tour-detail
                >{tool}</code>
              </div>
            </div>
            <:footer><span>Site</span><strong>regents.sh/patchbay</strong></:footer>
          </.screen>
        </div>
      </div>
    </section>
    """
  end

  attr :mode, :string, required: true
  attr :label, :string, required: true
  attr :title, :string, required: true
  attr :href, :string, required: true
  attr :link, :string, required: true
  slot :inner_block, required: true

  defp chapter(assigns) do
    ~H"""
    <article data-chapter={@mode}>
      <div class="pb-story__copy">
        <span class="pb-chapter-mode"><.mode_icon mode={@mode} /> {@label}</span>
        <h3>{@title}</h3>
        <p>{render_slot(@inner_block)}</p>
        <a class="go" href={@href}>
          {@link} <svg class="icon" aria-hidden="true"><use href="#icon-next" /></svg>
        </a>
      </div>
    </article>
    """
  end

  attr :mode, :string, required: true
  attr :label, :string, required: true
  slot :inner_block, required: true
  slot :footer, required: true

  defp screen(assigns) do
    ~H"""
    <div class="pb-instrument" data-scene={@mode}>
      <div class="pb-terminal-head"><.mode_icon mode={@mode} /><span>{@label}</span></div>
      {render_slot(@inner_block)}
      <div class="pb-screen-foot">{render_slot(@footer)}</div>
    </div>
    """
  end

  attr :mode, :string, required: true

  defp mode_icon(assigns) do
    ~H"""
    <svg
      class="pb-mode-icon"
      viewBox="0 0 20 20"
      fill="none"
      stroke="currentColor"
      stroke-width="1.5"
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      <path :if={@mode == "x402"} d="M11.25 2.5 4.5 11h5l-1 6.5L15.5 9h-5l.75-6.5Z" />
      <path
        :if={@mode == "cves"}
        d="m10 2.5 6 2.5v4.8c0 3.7-2.5 6.8-6 7.7-3.5-.9-6-4-6-7.7V5Zm0 4.3v3.7m0 2.7h.01"
      />
      <g :if={@mode == "webmcp"}>
        <circle cx="10" cy="10" r="7.2" />
        <path d="M2.8 10h14.4M10 2.8c2 2 3.1 4.5 3.1 7.2s-1.1 5.2-3.1 7.2C8 15.2 6.9 12.7 6.9 10S8 4.8 10 2.8Z" />
      </g>
    </svg>
    """
  end
end
