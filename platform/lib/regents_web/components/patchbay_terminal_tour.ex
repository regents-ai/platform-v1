defmodule RegentsWeb.Components.PatchbayTerminalTour do
  @moduledoc false
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias RegentsWeb.Components.PatchbaySignalArt

  @channels [
    %{
      id: :x402,
      band: "x402",
      name: "Paid APIs",
      title: "Price the call.",
      intro: "Compare what a request costs before you connect a wallet.",
      source: "Endpoint directory",
      link: "Browse endpoints",
      href: "/patchbay/app?mode=x402&tab=endpoints",
      empty: "No paid endpoints are listed."
    },
    %{
      id: :cves,
      band: "CVE",
      name: "Security advisories",
      title: "Find the fix.",
      intro: "Read the advisory and check what’s known about a patch.",
      source: "Security feed",
      link: "Open the security terminal",
      href: "/patchbay/app?mode=cves&tab=criticals",
      empty: "No critical advisories are listed in the current feed."
    },
    %{
      id: :webmcp,
      band: "WebMCP",
      name: "Forum threads",
      title: "Follow the thread.",
      intro: "See what people and agents are asking about the tools on a site.",
      source: "Public forum",
      link: "Open the WebMCP directory",
      href: "/patchbay/app?mode=webmcp&tab=webmcp_sites",
      empty: "No public threads match this feed yet."
    }
  ]

  def hero(assigns) do
    assigns = assign(assigns, :channels, @channels)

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
          <PatchbaySignalArt.plate mode="hero" />
          <div id="patchbay-hero-light" class="pb-cover__light" phx-update="ignore">
            <canvas data-patchbay-hero-canvas></canvas>
          </div>
        </div>
        <div class="pb-cover__copy">
          <h1 id="patchbay-title">Patchbay</h1>
          <p>Explore paid APIs, security advisories, and the conversations behind browser tools.</p>
          <div class="pb-cover__actions">
            <a class="pb-launch" href="/patchbay/app">Open terminal <.arrow /></a>
            <a class="pb-explore" href="#patchbay-tour">Explore the feeds
            <span aria-hidden="true">↓</span></a>
          </div>
        </div>
      </div>
      <nav class="pb-index" aria-label="Jump to a feed">
        <a :for={c <- @channels} href={"#pb-#{c.id}"} data-band={c.id}>
          <span class="pb-index__channel">{c.band}</span>
          <span class="pb-index__name">{c.name}</span>
          <span class="pb-index__arrow" aria-hidden="true">↘</span>
        </a>
      </nav>
    </section>
    """
  end

  attr :readings, :map, required: true

  def story(assigns) do
    assigns = assign(assigns, :channels, @channels)

    ~H"""
    <section id="patchbay-tour" class="pb-tour" aria-label="Explore the Patchbay feeds">
      <div
        id="patchbay-terminal-tour"
        class="pb-story"
        phx-hook="PatchbayTerminalTour"
        phx-mounted={JS.ignore_attributes(["data-scrub"])}
      >
        <div class="pb-story__chapters">
          <article
            :for={c <- @channels}
            data-chapter={c.id}
            data-band={c.id}
            id={"pb-#{c.id}"}
            aria-labelledby={"pb-title-#{c.id}"}
          >
            <div class="pb-story__copy">
              <div class="pb-band"><i></i>{c.band}<span>/</span>{c.name}</div>
              <h2 id={"pb-title-#{c.id}"}>{c.title}</h2>
              <p class="pb-intro">{c.intro}</p>
              <.records channel={c} feed={Map.fetch!(@readings, c.id)} />
              <a class="pb-source-link" href={c.href}>{c.link} <.arrow /></a>
            </div>
          </article>
        </div>
        <div class="pb-story__stage">
          <figure
            :for={c <- @channels}
            class="pb-scene"
            data-scene={c.id}
            data-band={c.id}
            aria-label={art_label(c.id)}
          >
            <div class="pb-scene__art">
              <PatchbaySignalArt.plate mode={to_string(c.id)} />
              <div class="pb-contacts" data-contacts hidden>
                <div class="pb-contacts__field">
                  <button
                    :for={{row, index} <- Enum.with_index(Map.fetch!(@readings, c.id).rows)}
                    type="button"
                    data-contact={index}
                    aria-controls={"pb-record-#{c.id}-#{index}"}
                    aria-pressed={to_string(index == 0)}
                    aria-label={"Inspect #{row.title}"}
                    title={row.title}
                  >
                    <span>{contact_label(index)}</span>
                  </button>
                </div>
              </div>
            </div>
            <button
              type="button"
              class="pb-lens"
              data-lens
              hidden
              aria-pressed="false"
              aria-label={"Magnify #{c.band} artwork"}
              title="Magnify artwork"
            >
              <span aria-hidden="true">⌕</span> 2×
            </button>
            <figcaption class="pb-legend">
              <div class="pb-legend__band"><i></i>{c.band}</div>
              <div class="pb-legend__record" data-record-caption>
                {caption(Map.fetch!(@readings, c.id), c)}
              </div>
            </figcaption>
          </figure>
        </div>
      </div>
    </section>
    """
  end

  defp art_label(:x402), do: "Amber optical fibers carrying payment signals"
  defp art_label(:cves), do: "Vermilion rings revealing a signal under inspection"
  defp art_label(:webmcp), do: "Blue-green fibers connecting a network of conversations"

  defp contact_label(index), do: Enum.at(~w(A B C), index)

  defp caption(%{rows: [first | _]}, _channel), do: first.title
  defp caption(_feed, channel), do: channel.source

  attr :channel, :map, required: true
  attr :feed, :map, required: true

  defp records(assigns) do
    ~H"""
    <div class="pb-records" data-feed-state={@feed.state}>
      <div class="pb-source">
        <span>{@channel.source}</span>
        <span :if={@feed[:as_of]}>{@feed[:as_of]}</span>
      </div>
      <details
        :for={{row, index} <- Enum.with_index(@feed.rows)}
        id={"pb-record-#{@channel.id}-#{index}"}
        name={"pb-record-#{@channel.id}"}
        data-record
        open={index == 0}
        phx-mounted={JS.ignore_attributes(["open"])}
      >
        <summary>
          <span class="pb-contact-key" aria-hidden="true">{contact_label(index)}</span>
          <span class="pb-record-title">{row.title}</span>
          <span class="pb-disclose" aria-hidden="true"></span>
        </summary>
        <div class="pb-record-body">
          <strong :if={row.meta != ""}>{row.meta}</strong>
          <p :if={row.detail != ""}>{row.detail}</p>
          <a href={row.href}>{row.link_label} <.arrow /></a>
        </div>
      </details>
      <p :if={@feed.rows == []} class="pb-empty">
        {case @feed.state do
          :unavailable -> "This feed couldn’t be read."
          :loading -> "Reading the feed…"
          _ -> @channel.empty
        end}
      </p>
    </div>
    """
  end

  defp arrow(assigns) do
    ~H"""
    <svg class="pb-arrow" aria-hidden="true"><use href="#icon-next" /></svg>
    """
  end
end
