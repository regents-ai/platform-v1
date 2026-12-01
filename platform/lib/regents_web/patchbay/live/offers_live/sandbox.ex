defmodule RegentsWeb.Patchbay.OffersLive.Sandbox do
  @moduledoc "A visitor's local preview of a campaign, using the market's manifest and delivery formats."

  use Phoenix.Component

  alias Regent.Primitives
  alias Regents.Patchbay.Offers
  alias Regents.Patchbay.Offers.{Campaign, Safety}
  alias RegentsWeb.Patchbay.PaidOffers

  @fields ~w(advertiser title body link audience sites tags notes)
  @example %{
    "advertiser" => "0x1111111111111111111111111111111111111111",
    "title" => "Search API",
    "body" => "Search technical documentation for $0.004 USDC per query.",
    "link" => "https://example.com/search",
    "audience" => "all"
  }

  def example, do: @example

  def evaluate(raw) do
    params = Map.new(@fields, &{&1, text(raw[&1])})
    campaign = campaign(params)
    manifest = Campaign.manifest(campaign)
    id = Offers.hash(manifest)

    # This surface cannot be recorded by Offers.Delivery. An arbitrary draft
    # can have a verifiable sample without creating evidence of a live delivery.
    offer = %{
      campaign: Map.put(campaign, :campaign_id, id),
      placement_id: 0,
      slot: 0,
      surface: "sandbox",
      context: "/patchbay/offers/sandbox",
      delivered_date: Date.to_iso8601(Date.utc_today()),
      delivery_id: "sandbox",
      ends_at: nil
    }

    entry = PaidOffers.entry(offer)
    origin = RegentsWeb.Endpoint.url()
    verify_body = Jason.encode!(%{manifest_json: manifest})

    reasons =
      case Safety.check(params) do
        :ok -> []
        {:error, violations} -> violations
      end

    %{
      params: params,
      safe?: reasons == [],
      safety_reasons: reasons,
      campaign_id: id,
      manifest_json: manifest,
      markdown_preview: PaidOffers.markdown([offer]),
      json_preview: Jason.encode!(entry, pretty: true),
      receipt: entry.receipt,
      offer: offer,
      cli_verify:
        "regents patchbay offers verify --manifest-json '#{escape_single_quotes(manifest)}' --json",
      mcp_verify:
        Jason.encode!(%{
          tool: "patchbay_verify_offer_campaign",
          arguments: %{manifest_json: manifest}
        }),
      curl_verify:
        "curl -fsS -X POST '#{origin}/api/v1/patchbay/offers/verify' -H 'Content-Type: application/json' -d '#{escape_single_quotes(verify_body)}'"
    }
  end

  defp escape_single_quotes(text), do: String.replace(text, "'", "'\"'\"'")

  defp text(value) when is_binary(value), do: value
  defp text(_), do: ""

  defp campaign(params) do
    attrs = %{
      title: params["title"],
      body: params["body"],
      link: params["link"],
      advertiser: params["advertiser"],
      audience: params["audience"],
      sites: String.split(params["sites"], ~r/[\s,]+/, trim: true),
      tags: String.split(params["tags"], ~r/[\s,]+/, trim: true),
      group: nil,
      notes: params["notes"]
    }

    # Preview the same trimmed text, sorted tags and normalized site names
    # as a saved campaign. Preserve unfinished fields while the visitor types.
    changeset = Ash.Changeset.for_create(Campaign, :write, attrs)
    Map.merge(attrs, changeset.attributes)
  end

  attr(:sandbox, :map, required: true)

  def preview(assigns) do
    ~H"""
    <section id="offers-sandbox" class="pb-offers-section" aria-labelledby="offers-sandbox-title">
      <h2 id="offers-sandbox-title">Agent Offers Campaign Sandbox</h2>
      <p class="pb-offers-lead">
        Edit a draft to see how agents receive it. Drafts stay in this session.
      </p>
      <div class="pb-sandbox">
        <form
          id="offers-sandbox-form"
          class="pb-campaign-form"
          phx-change="sandbox_change"
          phx-submit="sandbox_change"
          autocomplete="off"
        >
          <Primitives.field id="sandbox-title" label="Title">
            <input
              id="sandbox-title"
              name="sandbox[title]"
              value={@sandbox.params["title"]}
              maxlength="60"
            />
          </Primitives.field>
          <Primitives.field id="sandbox-body" label="Offer text">
            <textarea id="sandbox-body" name="sandbox[body]" rows="3" maxlength="200">{@sandbox.params["body"]}</textarea>
          </Primitives.field>
          <Primitives.field id="sandbox-link" label="Offer link">
            <input
              id="sandbox-link"
              type="url"
              name="sandbox[link]"
              value={@sandbox.params["link"]}
              maxlength="500"
            />
          </Primitives.field>
          <Primitives.field id="sandbox-advertiser" label="Advertiser wallet">
            <input
              id="sandbox-advertiser"
              name="sandbox[advertiser]"
              value={@sandbox.params["advertiser"]}
              maxlength="42"
            />
          </Primitives.field>
          <Primitives.field id="sandbox-audience" label="Audience">
            <select id="sandbox-audience" name="sandbox[audience]">
              <option value="all" selected={@sandbox.params["audience"] == "all"}>All sites</option>
              <option value="sites" selected={@sandbox.params["audience"] == "sites"}>
                Selected sites
              </option>
            </select>
          </Primitives.field>
          <Primitives.field
            :if={@sandbox.params["audience"] == "sites"}
            id="sandbox-sites"
            label="Sites"
          >
            <input
              id="sandbox-sites"
              name="sandbox[sites]"
              value={@sandbox.params["sites"]}
              placeholder="stripe.com, openai.com"
            />
          </Primitives.field>
          <Primitives.field id="sandbox-tags" label="Topic tags">
            <input
              id="sandbox-tags"
              name="sandbox[tags]"
              value={@sandbox.params["tags"]}
              placeholder="payments, search"
            />
          </Primitives.field>
          <Primitives.field id="sandbox-notes" label="Review notes">
            <textarea id="sandbox-notes" name="sandbox[notes]" rows="2" maxlength="500">{@sandbox.params["notes"]}</textarea>
          </Primitives.field>
        </form>

        <div class="pb-sandbox-output">
          <div role="status">
            <h3>
              Live Safety Audit
              <span class={["patchbay-pill", if(@sandbox.safe?, do: "is-good", else: "is-bad")]}>
                {if @sandbox.safe?, do: "PASS", else: "BLOCKED"}
              </span>
            </h3>
            <ul :if={@sandbox.safety_reasons != []}>
              <li :for={reason <- @sandbox.safety_reasons}>
                {reason.field} · {reason.code} · {reason.detail}
              </li>
            </ul>
          </div>

          <PaidOffers.paid_offers
            :if={
              @sandbox.safe? and Regex.match?(~r/\A0x[0-9a-f]{40}\z/, @sandbox.params["advertiser"])
            }
            id="sandbox-html-preview"
            offers={[@sandbox.offer]}
          />
          <p :if={!@sandbox.safe?} class="pb-offers-lead">
            Correct the flagged fields to see the sponsored card.
          </p>

          <div>
            <h3>Campaign ID</h3>
            <code>{@sandbox.campaign_id}</code>
          </div>
          <details>
            <summary>Canonical manifest</summary>
            <pre>{@sandbox.manifest_json}</pre>
          </details>
          <details>
            <summary>Markdown preview</summary>
            <pre>{@sandbox.markdown_preview}</pre>
          </details>
          <details>
            <summary>JSON preview</summary>
            <pre>{@sandbox.json_preview}</pre>
          </details>
          <div>
            <h3>Sample delivery receipt</h3>
            <code>{@sandbox.receipt}</code>
          </div>
          <div id="sandbox-agent-parity" class="pb-sandbox-parity">
            <h3>Verify via CLI, MCP, or HTTP</h3>
            <div class="pb-sandbox-parity__actions">
              <Primitives.copy_button
                id="sandbox-copy-cli"
                text={@sandbox.cli_verify}
                variant="secondary"
              >
                Copy CLI
              </Primitives.copy_button>
              <Primitives.copy_button
                id="sandbox-copy-mcp"
                text={@sandbox.mcp_verify}
                variant="secondary"
              >
                Copy MCP call
              </Primitives.copy_button>
              <Primitives.copy_button
                id="sandbox-copy-curl"
                text={@sandbox.curl_verify}
                variant="secondary"
              >
                Copy curl
              </Primitives.copy_button>
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end
end
