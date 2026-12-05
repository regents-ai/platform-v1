defmodule RegentsWeb.Patchbay.Journey do
  @moduledoc """
  Patchbay's landing page: the scroll journey after the hero and the demo that closes it.

  The journey plugs an agent into Patchbay's three public feeds, cable by cable: x402
  endpoints, security alerts and WebMCP sites. The demo below it shows the same three
  feeds as the terminal at `/patchbay/app` does. Every record and count is real, read from
  what the app already holds in memory: the commerce catalog and its stores, the briefings
  and known fixes built into the release, the mirrored advisories and the site directory.
  The last chapter's example Agent Offer is the one illustration: it reads no data.
  """

  use Phoenix.Component

  alias Regents.Patchbay.Assist.KnownFixes
  alias Regents.Patchbay.Commerce.Catalog
  alias Regents.Patchbay.Forum.SiteDirectory
  alias Regents.Patchbay.Forum.Types.SupportStatus
  alias Regents.Patchbay.Incidents
  alias Regents.Patchbay.Security.CveIndex
  alias RegentsWeb.Chain.TokenDisplay
  alias RegentsWeb.Components.Journey
  alias RegentsWeb.Patchbay.Forum.BoardHTML
  alias RegentsWeb.Patchbay.IncidentHTML

  @rows 5

  # The picture's wires, drawn once for each size, as the stylesheet places the parts: the
  # call from the agent to the site and its answer back, and each cable from its socket to
  # the agent, and as it hangs unplugged with its plug.
  @wires [
    wide: %{
      view: "0 0 640 448",
      call: "M104 168 C104 104 160 56 232 56",
      answer: "M232 56 C160 56 104 104 104 168",
      cables: [
        %{
          id: "x402",
          plugged: "M415 148 C320 148 268 216 176 216",
          loose: "M176 216 C236 216 252 298 290 316",
          plug: {290, 316}
        },
        %{
          id: "cves",
          plugged: "M415 220 C320 220 268 228 176 228",
          loose: "M176 228 C246 228 270 310 318 326",
          plug: {318, 326}
        },
        %{
          id: "webmcp",
          plugged: "M415 292 C320 292 268 240 176 240",
          loose: "M176 240 C256 240 292 318 346 330",
          plug: {346, 330}
        }
      ]
    },
    narrow: %{
      view: "0 0 360 352",
      call: "M66 84 C66 54 74 36 96 36",
      answer: "M96 36 C74 36 66 54 66 84",
      cables: [
        %{
          id: "x402",
          plugged: "M219 79 C168 79 160 124 116 124",
          loose: "M116 124 C142 124 140 192 150 210",
          plug: {150, 210}
        },
        %{
          id: "cves",
          plugged: "M219 133 C168 133 160 136 116 136",
          loose: "M116 136 C146 136 150 200 166 216",
          plug: {166, 216}
        },
        %{
          id: "webmcp",
          plugged: "M219 187 C168 187 160 148 116 148",
          loose: "M116 148 C150 148 162 206 182 220",
          plug: {182, 220}
        }
      ]
    }
  ]

  @typedoc "One record as a line: its title, a note in mono, a figure or word at its end, and its page."
  @type row :: %{
          title: String.t(),
          note: String.t(),
          meta: String.t() | nil,
          hot: boolean(),
          href: String.t()
        }

  @typedoc "One feed: its name, how many records it holds, and its newest five."
  @type feed :: %{
          id: String.t(),
          name: String.t(),
          count: String.t(),
          unit: String.t(),
          rows: [row()]
        }

  @doc "The records the journey and its demo draw, read once when the page opens."
  @spec reading() :: %{feeds: [feed()], fixes: String.t()}
  def reading do
    endpoints = Catalog.endpoints(%{})
    alerts = alerts()

    %{
      feeds: [
        feed("x402", "x402", length(endpoints), "endpoints", x402_rows(endpoints)),
        feed("cves", "CVEs", length(alerts), "alerts", Enum.take(alerts, @rows)),
        feed("webmcp", "WebMCP", SiteDirectory.total_listed(), "sites", webmcp_rows())
      ],
      fixes: TokenDisplay.count(length(KnownFixes.fixes()))
    }
  end

  defp feed(id, name, count, unit, rows),
    do: %{id: id, name: name, count: TokenDisplay.count(count), unit: unit, rows: rows}

  # One endpoint for each of the first five services, in the catalog's own order, that
  # names a price in dollars.
  defp x402_rows(endpoints) do
    endpoints
    |> Enum.chunk_by(& &1["service_slug"])
    |> Enum.flat_map(&(&1 |> Enum.find(fn endpoint -> priced?(endpoint) end) |> List.wrap()))
    |> Enum.take(@rows)
    |> Enum.map(fn endpoint ->
      %{
        title: endpoint["service_name"],
        note: "#{endpoint["method"]} #{endpoint["path"]}",
        meta: endpoint["price"],
        hot: false,
        href: BoardHTML.domain_path(endpoint["domain"])
      }
    end)
  end

  defp priced?(%{"price" => price}) when is_binary(price), do: String.contains?(price, "$")
  defp priced?(_endpoint), do: false

  # The site's own briefings and the critical advisories mirrored from cve.now, newest first.
  defp alerts do
    briefings =
      for incident <- Incidents.active() do
        %{
          date: incident.date,
          title: incident.title,
          note: "Briefing",
          meta: IncidentHTML.day(incident.date),
          hot: false,
          href: IncidentHTML.incident_path(incident)
        }
      end

    advisories =
      for advisory <- CveIndex.advisories() do
        date = advisory_date(advisory.modified_at)

        %{
          date: date,
          title: String.replace_prefix(advisory.title, advisory.id <> ": ", ""),
          note: advisory.id,
          meta: advisory_meta(advisory.exploited, date),
          hot: advisory.exploited,
          href:
            "/patchbay/app?" <> URI.encode_query(mode: "cves", tab: "criticals", q: advisory.id)
        }
      end

    (briefings ++ advisories)
    |> Enum.sort_by(& &1.date, &newer?/2)
    |> Enum.map(&Map.delete(&1, :date))
  end

  defp advisory_date(nil), do: nil

  defp advisory_date(modified_at) do
    {:ok, at, _offset} = DateTime.from_iso8601(modified_at)
    DateTime.to_date(at)
  end

  defp advisory_meta(true, _date), do: "Exploited"
  defp advisory_meta(false, nil), do: nil
  defp advisory_meta(false, date), do: IncidentHTML.day(date)

  defp newer?(_date, nil), do: true
  defp newer?(nil, _date), do: false
  defp newer?(a, b), do: Date.compare(a, b) != :lt

  defp webmcp_rows do
    for entry <- Enum.take(SiteDirectory.tracked_entries(), @rows) do
      {:ok, status} = SupportStatus.match(entry["support_status"])

      %{
        title: entry["display_name"],
        note: entry["origin"],
        meta: BoardHTML.support_status_label(status),
        hot: false,
        href: BoardHTML.domain_path(entry["origin"])
      }
    end
  end

  attr :reading, :map, required: true

  @doc "The journey: six chapters beside the patch panel the story plugs in."
  def story(assigns) do
    ~H"""
    <Journey.story
      id="signals"
      hook="PatchbayJourney"
      title="Signals"
      lede="Three public feeds your agent can read before it calls anything."
      class="pbj"
    >
      <:chapter index="01" title="Agent">
        <p>Your agent calls sites and tools all day. When a call fails, it needs to know why.</p>
      </:chapter>
      <:chapter index="02" title="x402">
        <p>Paid endpoints, with the price each one asks before your agent calls it.</p>
        <.go href="/patchbay/app?mode=x402&tab=endpoints">Endpoints</.go>
      </:chapter>
      <:chapter index="03" title="CVEs">
        <p>Critical and exploited advisories, and whether a fix is out.</p>
        <.go href="/patchbay/incidents">Alerts</.go>
      </:chapter>
      <:chapter index="04" title="WebMCP">
        <p>Sites that publish tools a browser agent can use.</p>
        <.go href="/patchbay/sites">Sites</.go>
      </:chapter>
      <:chapter index="05" title="Fix">
        <p>A fix someone verified, ready for your agent to apply.</p>
        <.go href="/patchbay/known-fixes">Known fixes</.go>
      </:chapter>
      <:chapter index="06" title="Offers">
        <p>
          Optional paid messages from advertisers. An approved one shows with a paid label beside a matching thread. Questions, replies and fixes stay free.
        </p>
        <.go href="/patchbay/offers">Agent Offers</.go>
        <.go href="/patchbay/offers#offers-sandbox">Sandbox</.go>
      </:chapter>
      <:stage>
        <.picture feeds={@reading.feeds} fixes={@reading.fixes} />
      </:stage>
    </Journey.story>
    """
  end

  attr :href, :string, required: true
  slot :inner_block, required: true

  defp go(assigns) do
    ~H"""
    <a class="go" href={@href}>
      {render_slot(@inner_block)} <Regent.Icons.icon name="chevron-right" class="icon" />
    </a>
    """
  end

  attr :feeds, :list, required: true
  attr :fixes, :string, required: true

  # The patch panel: the agent on the left, the call it makes to a site, the three cables
  # and their sockets, the feeds coming in, and the readout of the record in view, ending
  # on an example offer. The wires are drawn for each size; the stylesheet shows the set
  # that fits the screen.
  defp picture(assigns) do
    assigns = assign(assigns, wires: @wires)

    ~H"""
    <div class="pbj-pic">
      <svg
        :for={{size, wires} <- @wires}
        class={"pbj-pic__wires pbj-pic__wires--#{size}"}
        viewBox={wires.view}
      >
        <Journey.wire name="call" d={wires.call} comet />
        <g class="pbj-answer" data-tone="bad">
          <Journey.wire name="failed" d={wires.answer} comet />
        </g>
        <g class="pbj-answer" data-tone="good">
          <Journey.wire name="fixed" d={wires.answer} comet />
        </g>
        <g :for={cable <- wires.cables} class="pbj-loose" data-mode={cable.id} data-tone={cable.id}>
          <Journey.wire name={cable.id <> "-loose"} d={cable.loose} />
          <circle class="pbj-plug" cx={elem(cable.plug, 0)} cy={elem(cable.plug, 1)} r="4.5" />
        </g>
        <g :for={cable <- wires.cables} class="pbj-cable" data-mode={cable.id} data-tone={cable.id}>
          <Journey.wire name={cable.id} d={cable.plugged} lit comet />
        </g>
      </svg>

      <div class="pbj-site"><span class="label">Site</span></div>

      <div class="pbj-agent">
        <span class="pbj-glow pbj-agent__failed" data-tone="bad" data-lit><Journey.lit /></span>
        <span class="pbj-glow pbj-agent__fixed" data-tone="good" data-lit><Journey.lit /></span>
        <Journey.cube class="pbj-agent__cube" size="3rem" />
        <span class="pbj-agent__name">Agent</span>
      </div>

      <div class="pbj-panel">
        <span class="label pbj-panel__name">Patchbay</span>
        <div :for={feed <- @feeds} class="pbj-socket" data-mode={feed.id} data-tone={feed.id}>
          <span class="pbj-socket__port">
            <span class="pbj-glow" data-lit><Journey.lit /></span>
          </span>
          <span class="pbj-socket__name">{feed.name}</span>
        </div>
      </div>

      <Journey.stream
        :for={feed <- @feeds}
        class="pbj-feed"
        data-mode={feed.id}
        data-tone={feed.id}
      />

      <div class="pbj-readout">
        <div class="pbj-screen" data-screen="1">
          <span class="label pbj-screen__label">Call</span>
          <span class="pbj-screen__state" data-tone="bad">Failed</span>
        </div>
        <div
          :for={{feed, n} <- Enum.with_index(@feeds, 2)}
          class="pbj-screen"
          data-screen={n}
          data-tone={feed.id}
        >
          <span class="pbj-screen__head">
            <span class="label pbj-screen__label">{feed.name}</span>
            <span class="pbj-screen__count">
              <span class="pbj-screen__figure" data-count>{feed.count}</span> {feed.unit}
            </span>
          </span>
          <.line row={List.first(feed.rows)} />
        </div>
        <div class="pbj-screen" data-screen="5">
          <span class="pbj-screen__head">
            <span class="label pbj-screen__label">Fix</span>
            <span class="pbj-screen__count">
              <span class="pbj-screen__figure" data-count>{@fixes}</span> known fixes
            </span>
          </span>
          <span class="pbj-chip" data-tone="good">
            <span class="pbj-glow" data-lit><Journey.lit /></span> Verified
          </span>
        </div>
        <div class="pbj-screen" data-screen="6" data-tone="x402">
          <span class="pbj-screen__head">
            <span class="label pbj-screen__label">Offer</span>
            <span class="pbj-screen__count">Example</span>
          </span>
          <span class="pbj-line">
            <span class="pbj-line__title">Uptime alerts for your API.</span>
            <span class="pbj-line__note">Example Co.</span>
            <span class="pbj-chip">
              <span class="pbj-glow" data-lit><Journey.lit /></span> Paid
            </span>
          </span>
        </div>
      </div>
    </div>
    """
  end

  attr :row, :map, required: true

  @doc "A record as one line, however long its title: the readout's, and each of the demo's rows."
  def line(%{row: nil} = assigns) do
    ~H"""
    <span class="pbj-line pbj-line--empty">Nothing yet</span>
    """
  end

  def line(assigns) do
    ~H"""
    <span class="pbj-line">
      <span class="pbj-line__title">{@row.title}</span>
      <span class="pbj-line__note">{@row.note}</span>
      <span :if={@row.meta} class="pbj-line__meta" data-hot={@row.hot}>{@row.meta}</span>
    </span>
    """
  end
end
