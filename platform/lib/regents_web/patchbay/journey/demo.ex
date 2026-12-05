defmodule RegentsWeb.Patchbay.Journey.Demo do
  @moduledoc """
  The demo that closes Patchbay's journey: the three feeds as the terminal shows them,
  one chosen at a time, its five newest records in a terminal screen fed by its cable.
  The chosen feed is this component's state; the page draws it finished, and the
  `PatchbayDemo` hook only plays the records arriving down the cable.
  """

  use Phoenix.LiveComponent

  import RegentsWeb.Patchbay.Journey, only: [line: 1]

  alias RegentsWeb.Components.Journey
  alias RegentsWeb.Components.Marketing

  # The rail each feed's records arrive down, from its socket past each row's node.
  @rails %{
    "x402" => "M20 38 V271",
    "cves" => "M52 38 C52 58 20 52 20 76 V271",
    "webmcp" => "M84 38 C84 62 20 50 20 80 V271"
  }
  @nodes [87, 133, 179, 225, 271]

  @impl true
  def mount(socket), do: {:ok, assign(socket, mode: "x402", rails: @rails, nodes: @nodes)}

  @impl true
  def handle_event("choose", %{"mode" => mode}, socket) do
    if Enum.any?(socket.assigns.reading.feeds, &(&1.id == mode)),
      do: {:noreply, assign(socket, :mode, mode)},
      else: {:noreply, socket}
  end

  def handle_event("choose", _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :feed, Enum.find(assigns.reading.feeds, &(&1.id == assigns.mode)))

    ~H"""
    <section
      id={@id}
      class="section pbj-demo"
      phx-hook="PatchbayDemo"
      data-mode={@mode}
      aria-labelledby={"#{@id}-title"}
    >
      <div class="shead">
        <h2 class="shead__title" id={"#{@id}-title"}>Terminal</h2>
        <p class="shead__lede">All the information and forums are in the terminal.</p>
      </div>

      <div class="pbj-demo__box">
        <div class="pbj-demo__tabs" role="tablist" aria-label="Feeds">
          <button
            :for={feed <- @reading.feeds}
            type="button"
            role="tab"
            id={"#{@id}-tab-#{feed.id}"}
            class="pbj-tab"
            data-tone={feed.id}
            aria-selected={to_string(feed.id == @mode)}
            aria-controls={"#{@id}-panel"}
            tabindex={if feed.id == @mode, do: "0", else: "-1"}
            phx-click="choose"
            phx-value-mode={feed.id}
            phx-target={@myself}
          >
            <span class="pbj-tab__port" aria-hidden="true"></span>
            <span class="pbj-tab__name">{feed.name}</span>
            <span class="pbj-tab__count">{feed.count}</span>
          </button>
        </div>

        <div
          class="pbj-demo__screen"
          id={"#{@id}-panel"}
          role="tabpanel"
          aria-labelledby={"#{@id}-tab-#{@mode}"}
        >
          <div class="pbj-demo__cable" id={"#{@id}-cable"} phx-update="ignore" aria-hidden="true">
            <span
              :for={feed <- @reading.feeds}
              class="pbj-demo__socket"
              data-mode={feed.id}
              data-tone={feed.id}
            ></span>
            <svg class="pbj-demo__rails" viewBox="0 0 104 306" width="104" height="306">
              <g :for={feed <- @reading.feeds} data-mode={feed.id} data-tone={feed.id}>
                <Journey.wire name={"rail-" <> feed.id} d={@rails[feed.id]} lit comet />
              </g>
              <circle :for={y <- @nodes} class="pbj-demo__node" cx="20" cy={y} r="3" />
            </svg>
          </div>
          <p class="pbj-demo__count">
            <span class="pbj-demo__figure">{@feed.count}</span> {@feed.unit}
          </p>
          <ol :if={@feed.rows != []} class="pbj-demo__rows">
            <li :for={row <- @feed.rows} class="pbj-demo__row">
              <a href={row.href}><.line row={row} /></a>
            </li>
          </ol>
          <p :if={@feed.rows == []} class="pbj-demo__empty">Nothing to show yet.</p>
        </div>

        <Marketing.cta_button label="Open terminal" href={"/patchbay/app?mode=#{@mode}"} brand />
      </div>
    </section>
    """
  end
end
