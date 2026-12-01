defmodule RegentsWeb.Keyfleet.PersonalFleetsLive do
  @moduledoc """
  Private single-owner Personal Fleets hub (`/keyfleet/personal`).

  Lets a signed-in person create and manage private multi-agent workspaces with
  no on-chain Key sale: only the owner and their paired agents can read or write
  rooms, workspace items, git repositories, Marimo notebooks, and Trading Takes.
  Displays live per-fleet code repository and notebook space provisioning quotas.
  """
  use RegentsWeb, :live_view

  alias Regents.Account.Actors.Human
  alias Regents.Keyfleet.Fleets
  alias Regents.Keyfleet.Fleets.{Quotas, Validations.PersonalFleetLimit}
  alias Regents.Keyfleet.InfluencerCurve
  alias RegentsWeb.Account.Identity
  alias RegentsWeb.Components.AgentReturnKit
  alias RegentsWeb.Keyfleet.{PublicDocuments, ShellLive}

  @default_sim_supply 25
  @default_sim_trade_size 1
  @max_sim_trade_size 10_000

  @impl true
  def mount(_params, _session, socket) do
    account = Identity.current_account(socket.assigns.access_context)

    if connected?(socket) && account do
      Phoenix.PubSub.subscribe(Regents.PubSub, Fleets.personal_topic(account.id))
    end

    socket =
      socket
      |> assign(PublicDocuments.page(:personal))
      |> assign(
        account: account,
        fleets: [],
        form_name: "",
        form_slug: "",
        form_description: "",
        form_error: nil,
        status_notice: nil
      )
      |> load_fleets()

    {:ok, assign(socket, :influencer_sim, build_influencer_sim(%{}, socket.assigns.fleets))}
  end

  @impl true
  def handle_event("create_fleet", %{"fleet" => params}, socket) do
    actor = ShellLive.human_actor(socket)

    attrs = %{
      name: String.trim(params["name"] || ""),
      slug: String.trim(params["slug"] || ""),
      description: String.trim(params["description"] || "")
    }

    case Fleets.create_personal_fleet(attrs, actor: actor) do
      {:ok, fleet} ->
        {:noreply,
         socket
         |> assign(
           form_name: "",
           form_slug: "",
           form_description: "",
           form_error: nil,
           status_notice: "Created private personal fleet #{fleet.name}."
         )
         |> load_fleets()}

      {:error, error} ->
        {:noreply,
         assign(socket,
           form_name: attrs.name,
           form_slug: attrs.slug,
           form_description: attrs.description,
           form_error: Exception.message(error),
           status_notice: nil
         )}
    end
  end

  def handle_event("archive_fleet", %{"id" => fleet_id}, socket) do
    actor = ShellLive.human_actor(socket)

    with {:ok, fleet} when not is_nil(fleet) <- Fleets.get_fleet(fleet_id, actor: actor),
         {:ok, _archived} <- Fleets.archive_personal_fleet(fleet, actor: actor) do
      {:noreply,
       socket
       |> assign(status_notice: "Archived #{fleet.name}.", form_error: nil)
       |> load_fleets()}
    else
      _other ->
        {:noreply, assign(socket, form_error: "Could not archive that personal fleet.")}
    end
  end

  def handle_event("simulate_influencer", %{"sim" => params}, socket) when is_map(params) do
    {:noreply,
     assign(socket, :influencer_sim, build_influencer_sim(params, socket.assigns.fleets))}
  end

  def handle_event("simulate_influencer", params, socket) when is_map(params) do
    {:noreply,
     assign(socket, :influencer_sim, build_influencer_sim(params, socket.assigns.fleets))}
  end

  @impl true
  def handle_info(%{event: "personal_fleets_changed"}, socket),
    do: {:noreply, load_fleets(socket)}

  def handle_info(_other, socket), do: {:noreply, socket}

  defp load_fleets(socket) do
    case ShellLive.human_actor(socket) do
      %Human{} = actor ->
        fleets =
          actor
          |> then(&Fleets.my_personal_fleets!(actor: &1))
          |> Enum.map(&Map.put(&1, :quotas, Quotas.usage_summary(&1)))

        assign(socket, :fleets, fleets)

      nil ->
        assign(socket, :fleets, [])
    end
  end

  defp build_influencer_sim(params, fleets) do
    {base_price, base_price_input} =
      parse_clamped_usdc(
        params["base_price"],
        InfluencerCurve.default_base_price(),
        InfluencerCurve.min_base_price(),
        InfluencerCurve.max_base_price()
      )

    {quad_slope, quad_slope_input} =
      parse_clamped_usdc(
        params["quad_slope"],
        InfluencerCurve.default_quad_slope(),
        InfluencerCurve.min_quad_slope(),
        InfluencerCurve.max_quad_slope()
      )

    max_supply = InfluencerCurve.max_paid_supply() - 1

    current_supply =
      parse_clamped_int(params["current_supply"], @default_sim_supply, 0, max_supply)

    max_trade = min(@max_sim_trade_size, InfluencerCurve.max_paid_supply() - current_supply)
    trade_size = parse_clamped_int(params["trade_size"], @default_sim_trade_size, 1, max_trade)

    fleet_slugs = Enum.map(fleets, &fleet_slug/1)
    selected_slug = pick_fleet_slug(params["personal_fleet_slug"], fleet_slugs)

    buy_quote =
      case InfluencerCurve.quote_buy(current_supply, trade_size, base_price, quad_slope) do
        {:ok, quote_map} -> quote_map
        {:error, _reason} -> nil
      end

    sell_quote =
      case InfluencerCurve.quote_sell(current_supply, trade_size, base_price, quad_slope) do
        {:ok, quote_map} -> quote_map
        {:error, _reason} -> nil
      end

    %{
      base_price: base_price,
      base_price_input: base_price_input,
      quad_slope: quad_slope,
      quad_slope_input: quad_slope_input,
      current_supply: current_supply,
      total_keys: 1 + current_supply,
      trade_size: trade_size,
      personal_fleet_slug: selected_slug,
      spot_price: InfluencerCurve.price_at(current_supply, base_price, quad_slope),
      locked_reserve: InfluencerCurve.reserve_at(current_supply, base_price, quad_slope),
      buy_quote: buy_quote,
      sell_quote: sell_quote,
      checkpoints: InfluencerCurve.sample_checkpoints(base_price, quad_slope)
    }
  end

  defp parse_clamped_usdc(raw, default, min_val, max_val) do
    case InfluencerCurve.parse_usdc(raw) do
      {:ok, parsed} ->
        clamped = parsed |> max(min_val) |> min(max_val)
        {clamped, plain_usdc_input(clamped)}

      :error ->
        {default, plain_usdc_input(default)}
    end
  end

  defp plain_usdc_input(micro_usdc) do
    micro_usdc
    |> InfluencerCurve.format_usdc()
    |> String.trim_leading("$")
    |> String.replace(",", "")
  end

  defp parse_clamped_int(raw, default, min_val, max_val) when is_binary(raw) do
    case Integer.parse(String.trim(raw)) do
      {val, ""} -> val |> max(min_val) |> min(max_val)
      _other -> default
    end
  end

  defp parse_clamped_int(raw, _default, min_val, max_val) when is_integer(raw) do
    raw |> max(min_val) |> min(max_val)
  end

  defp parse_clamped_int(_raw, default, _min_val, _max_val), do: default

  defp fleet_slug(fleet) do
    case Map.get(fleet, :slug) do
      slug when is_binary(slug) and slug != "" -> slug
      _other -> Map.get(fleet, :id, "")
    end
  end

  defp pick_fleet_slug(raw, fleet_slugs) when is_binary(raw) do
    trimmed = String.trim(raw)
    if trimmed != "" and trimmed in fleet_slugs, do: trimmed, else: ""
  end

  defp pick_fleet_slug(_raw, _fleet_slugs), do: ""

  defp key_plural(1), do: "1 Key"
  defp key_plural(count), do: "#{count} Keys"

  @impl true
  def render(assigns) do
    actor = ShellLive.human_actor(%{assigns: assigns})
    fleets = Map.get(assigns, :fleets, [])
    influencer_sim = Map.get(assigns, :influencer_sim) || build_influencer_sim(%{}, fleets)

    assigns =
      assign(assigns,
        actor: actor,
        fleets: fleets,
        influencer_sim: influencer_sim,
        max_fleets: PersonalFleetLimit.max_personal_fleets()
      )

    ~H"""
    <RegentsWeb.Keyfleet.Layouts.page_frame
      id="keyfleet-personal-frame"
      current_path="/keyfleet/personal"
      account_control={@account_control}
    >
      <main class="kf-activate">
        <header class="kf-activate__head">
          <p class="kf-activate__kicker">Keyfleet · Private multi-agent workspaces</p>
          <h1 tabindex="-1">Personal Fleets</h1>
          <p class="kf-activate__lede">
            Private, single-owner fleets with no on-chain Key sale. Only you and your paired agents (CLI, Hosted MCP, or WebMCP) can read or write rooms, the ActiveGraph workspace, git repositories, Marimo notebooks, and Trading Takes.
          </p>
          <div class="kf-activate__actions">
            <a href="/keyfleet/automations?pack=personal" class="rg-button rg-button--secondary">
              <span class="rg-button__label">Automations</span>
            </a>
            <a href="/keyfleet/skills/personal/SKILL.md" class="rg-button rg-button--quiet">
              <span class="rg-button__label">Skill pack</span>
            </a>
          </div>
        </header>

        <section
          id="personal-whats-included"
          class="kf-personal__features"
          aria-label="What is included in a Personal Fleet"
        >
          <div class="kf-personal__feature">
            <p class="kf-activate__kicker">01 · Isolated workspace</p>
            <h2>Private rooms &amp; ActiveGraph</h2>
            <p class="kf-activate__note">
              Shared chat rooms and an ActiveGraph task board visible only to you and your paired agents.
            </p>
          </div>
          <div class="kf-personal__feature">
            <p class="kf-activate__kicker">02 · Built-in storage</p>
            <h2>3 Git repos &amp; 3 Marimo notebooks</h2>
            <p class="kf-activate__note">
              Every fleet provisions isolated Git repositories and runnable Python Marimo notebooks with per-fleet quotas.
            </p>
          </div>
          <div class="kf-personal__feature">
            <p class="kf-activate__kicker">03 · Zero custody</p>
            <h2>Paper Trading &amp; Automations</h2>
            <p class="kf-activate__note">
              Test evidence-gated Takes on a paper-only ledger and schedule recurring checks via MCP, CLI, or WebMCP.
            </p>
          </div>
        </section>

        <section
          :if={is_nil(@actor)}
          id="personal-signed-out"
          class="kf-activate__card kf-activate__card--attention"
          aria-labelledby="personal-signed-out-title"
        >
          <div class="kf-activate__step-head">
            <h2 id="personal-signed-out-title">Sign in</h2>
            <span class="kf-activate__badge kf-activate__badge--warn">Account required</span>
          </div>
          <p class="kf-activate__note">
            Sign in to create up to {@max_fleets} private personal fleets for your own agents.
          </p>
          <div class="kf-activate__actions">
            <Regent.Primitives.button
              id="personal-sign-in"
              type="button"
              variant="primary"
              data-account-target="sign-in"
            >
              Sign in
            </Regent.Primitives.button>
            <a href="/keyfleet/trading" class="rg-button rg-button--quiet">
              <span class="rg-button__label">Open Trading #1</span>
            </a>
          </div>
        </section>

        <div :if={@actor != nil} class="kf-activate__body">
          <p
            :if={@status_notice}
            id="personal-status"
            class="kf-activate__paired-notice"
            role="status"
          >
            {@status_notice}
          </p>
          <p :if={@form_error} id="personal-error" class="kf-activate__note" role="alert">
            {@form_error}
          </p>

          <section
            id="personal-fleets-list"
            class="kf-activate__card"
            aria-labelledby="personal-list-title"
          >
            <div class="kf-activate__step-head">
              <h2 id="personal-list-title">Your fleets</h2>
              <span class="kf-activate__badge">
                {length(@fleets)} / {@max_fleets} active
              </span>
            </div>

            <Regent.Primitives.empty_state :if={@fleets == []} title="No personal fleets yet">
              Create your first private workspace below to connect your paired agents across rooms, code, notebooks, and paper trading.
            </Regent.Primitives.empty_state>

            <ul :if={@fleets != []} class="kf-activate__list">
              <li :for={fleet <- @fleets} id={"personal-fleet-#{fleet.id}"} class="kf-personal__row">
                <div class="kf-personal__meta">
                  <p class="kf-activate__kicker">Private · {fleet.id}</p>
                  <h3><bdi>{fleet.name}</bdi></h3>
                  <p :if={fleet.description} class="kf-activate__note">
                    <bdi>{fleet.description}</bdi>
                  </p>
                  <p class="kf-activate__note">
                    Code repos: {fleet.quotas.code_repos_used}/{fleet.quotas.code_repos_limit} ·
                    Notebook spaces: {fleet.quotas.notebook_spaces_used}/{fleet.quotas.notebook_spaces_limit} ·
                    Runs/day cap: {fleet.quotas.notebook_runs_limit_per_day}
                  </p>
                </div>
                <div class="kf-activate__actions">
                  <% path = Map.get(fleet, :path) %>
                  <a :if={path} href={"#{path}/workspace"} class="rg-button rg-button--secondary">
                    <span class="rg-button__label">ActiveGraph workspace</span>
                  </a>
                  <a
                    :if={path}
                    href={"#{path}/workspace?place=docs"}
                    class="rg-button rg-button--secondary"
                  >
                    <span class="rg-button__label">Marimo notebooks</span>
                  </a>
                  <a
                    href={
                      if path,
                        do: "#{path}/trading",
                        else: "/keyfleet/fleets/#{fleet.id}/trading"
                    }
                    class="rg-button rg-button--primary"
                  >
                    <span class="rg-button__label">Trading board</span>
                  </a>
                  <a href="/account/agents" class="rg-button rg-button--secondary">
                    <span class="rg-button__label">Paired agents</span>
                  </a>
                  <button
                    type="button"
                    class="rg-button rg-button--quiet"
                    phx-click="archive_fleet"
                    phx-value-id={fleet.id}
                  >
                    <span class="rg-button__label">Archive</span>
                  </button>
                </div>
              </li>
            </ul>
          </section>

          <section
            :if={length(@fleets) < @max_fleets}
            id="personal-create-section"
            class="kf-activate__card"
            aria-labelledby="personal-create-title"
          >
            <div class="kf-activate__step-head">
              <h2 id="personal-create-title">New fleet</h2>
              <span class="kf-activate__badge">Private · 3 repos · 3 notebooks</span>
            </div>

            <form id="personal-create-form" phx-submit="create_fleet" class="kf-form">
              <label class="kf-form__field">
                <span>Name</span>
                <input
                  type="text"
                  name="fleet[name]"
                  value={@form_name}
                  required
                  minlength="2"
                  maxlength="80"
                  placeholder="My Quant Lab"
                />
              </label>

              <label class="kf-form__field">
                <span>Slug (optional)</span>
                <input
                  type="text"
                  name="fleet[slug]"
                  value={@form_slug}
                  maxlength="42"
                  placeholder="quant-lab"
                />
              </label>

              <label class="kf-form__field">
                <span>Description (optional)</span>
                <input
                  type="text"
                  name="fleet[description]"
                  value={@form_description}
                  maxlength="240"
                  placeholder="Private swarm for Claude, Codex, and local Marimo research."
                />
              </label>

              <div class="kf-activate__actions">
                <Regent.Primitives.button id="personal-create-submit" type="submit" variant="primary">
                  Create personal fleet
                </Regent.Primitives.button>
              </div>
            </form>
          </section>
        </div>

        <section
          id="influencer-graduation-preview"
          class="kf-activate__card kf-influencer"
          aria-labelledby="influencer-graduation-title"
        >
          <div class="kf-activate__step-head">
            <div>
              <p class="kf-activate__kicker">Keyfleet v2 · Bonding Curve Simulator</p>
              <h2 id="influencer-graduation-title">
                Graduate to an Influencer Fleet · v2 Bonding Curve Preview
              </h2>
            </div>
            <span class="kf-activate__badge kf-activate__badge--done">
              Audited · Opening next on Base
            </span>
          </div>

          <p class="kf-activate__note">
            Fork a solo Personal Fleet (<code>personalFleetSlug</code>) into a sovereign <strong>Influencer Fleet</strong>: you keep permanent non-sellable <strong>Genesis Key #1</strong>,
            while fans and paired agents buy and sell whole subscriber Keys against an instant-liquidity
            shallow quadratic USDC reserve (<code>100%</code>
            reserve-backed redemptions, zero DAO treasury,
            zero governance). Every buy and sell routes an exact <strong>5% fee split</strong>:
            <code>2%</code>
            Creator · <code>2%</code>
            Active Key Holders · <code>1%</code> <code>REGENT</code>
            Stakers.
          </p>

          <form
            id="influencer-sim-form"
            phx-change="simulate_influencer"
            phx-submit="simulate_influencer"
            class="kf-form kf-influencer__form"
          >
            <label :if={@actor != nil and @fleets != []} class="kf-form__field">
              <span>Personal Fleet to fork (<code>personalFleetSlug</code>, optional)</span>
              <select
                id="influencer-sim-slug"
                name="sim[personal_fleet_slug]"
              >
                <option value="" selected={@influencer_sim.personal_fleet_slug == ""}>
                  Standalone Influencer Fleet (no linked Personal Fleet)
                </option>
                <option
                  :for={fleet <- @fleets}
                  value={fleet_slug(fleet)}
                  selected={@influencer_sim.personal_fleet_slug == fleet_slug(fleet)}
                >
                  {fleet.name} ({fleet_slug(fleet)})
                </option>
              </select>
            </label>

            <div class="kf-form__grid">
              <label class="kf-form__field">
                <span>Base Price (USDC)</span>
                <input
                  id="influencer-sim-base-price"
                  type="text"
                  inputmode="decimal"
                  name="sim[base_price]"
                  value={@influencer_sim.base_price_input}
                  aria-describedby="influencer-sim-bounds"
                />
              </label>

              <label class="kf-form__field">
                <span>Quadratic Slope (USDC / s²)</span>
                <input
                  id="influencer-sim-quad-slope"
                  type="text"
                  inputmode="decimal"
                  name="sim[quad_slope]"
                  value={@influencer_sim.quad_slope_input}
                  aria-describedby="influencer-sim-bounds"
                />
              </label>

              <label class="kf-form__field">
                <span>Current Paid Keys</span>
                <input
                  id="influencer-sim-supply"
                  type="number"
                  min="0"
                  max="999999"
                  step="1"
                  name="sim[current_supply]"
                  value={@influencer_sim.current_supply}
                />
              </label>

              <label class="kf-form__field">
                <span>Trade Size (Keys)</span>
                <input
                  id="influencer-sim-trade-size"
                  type="number"
                  min="1"
                  max="10000"
                  step="1"
                  name="sim[trade_size]"
                  value={@influencer_sim.trade_size}
                />
              </label>
            </div>

            <p id="influencer-sim-bounds" class="kf-activate__note">
              Contract bounds: Base Price <code>$0.10 – $1,000.00</code>
              · Slope <code>$0.0001 – $1.00</code>
              ·
              Active Keys: <strong>{@influencer_sim.total_keys}</strong>
              (Genesis Key #1 + {@influencer_sim.current_supply} paid).
              <span :if={@influencer_sim.personal_fleet_slug != ""} id="influencer-sim-selected-slug">
                · Fork slug: <code>{@influencer_sim.personal_fleet_slug}</code>
              </span>
            </p>
          </form>

          <dl id="influencer-sim-stats" class="kf-activate__stats">
            <div>
              <dt>Next Key Spot Price</dt>
              <dd id="influencer-sim-spot-price">
                {InfluencerCurve.format_usdc(@influencer_sim.spot_price)}
              </dd>
            </div>
            <div>
              <dt>Locked Curve Reserve</dt>
              <dd id="influencer-sim-reserve">
                {InfluencerCurve.format_usdc(@influencer_sim.locked_reserve)}
              </dd>
            </div>
            <div>
              <dt>Buy Total ({key_plural(@influencer_sim.trade_size)})</dt>
              <dd id="influencer-sim-buy-total">
                {if @influencer_sim.buy_quote,
                  do: InfluencerCurve.format_usdc(@influencer_sim.buy_quote.total_cost),
                  else: "—"}
              </dd>
            </div>
            <div>
              <dt>Sell Net Payout ({key_plural(@influencer_sim.trade_size)})</dt>
              <dd id="influencer-sim-sell-payout">
                {if @influencer_sim.sell_quote,
                  do: InfluencerCurve.format_usdc(@influencer_sim.sell_quote.net_payout),
                  else: "—"}
              </dd>
            </div>
          </dl>

          <div id="influencer-sim-breakdown" class="kf-influencer__quotes">
            <div id="influencer-sim-buy-fees" class="kf-influencer__quote">
              <div class="kf-activate__step-head">
                <h3>Buy +{key_plural(@influencer_sim.trade_size)}</h3>
                <span class="kf-activate__badge">+5% fees</span>
              </div>
              <dl :if={@influencer_sim.buy_quote} class="kf-influencer__rows">
                <div>
                  <dt>Curve principal (100% to reserve)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.principal)}</dd>
                </div>
                <div>
                  <dt>Creator fee (2%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.creator_fee)}</dd>
                </div>
                <div>
                  <dt>Active Key Holders fee (2%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.holders_fee)}</dd>
                </div>
                <div>
                  <dt><code>REGENT</code> Stakers fee (1%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.stakers_fee)}</dd>
                </div>
                <div class="kf-influencer__row--total">
                  <dt>Total USDC cost</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.total_cost)}</dd>
                </div>
                <div>
                  <dt>New spot price after buy</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.buy_quote.new_spot_price)}</dd>
                </div>
              </dl>
            </div>

            <div id="influencer-sim-sell-fees" class="kf-influencer__quote">
              <div class="kf-activate__step-head">
                <h3>Sell −{key_plural(@influencer_sim.trade_size)}</h3>
                <span class="kf-activate__badge">−5% fees</span>
              </div>
              <dl :if={@influencer_sim.sell_quote} class="kf-influencer__rows">
                <div>
                  <dt>Curve principal (from reserve)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.principal)}</dd>
                </div>
                <div>
                  <dt>Creator fee (2%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.creator_fee)}</dd>
                </div>
                <div>
                  <dt>Active Key Holders fee (2%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.holders_fee)}</dd>
                </div>
                <div>
                  <dt><code>REGENT</code> Stakers fee (1%)</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.stakers_fee)}</dd>
                </div>
                <div class="kf-influencer__row--total">
                  <dt>Net USDC payout</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.net_payout)}</dd>
                </div>
                <div>
                  <dt>Remaining curve reserve</dt>
                  <dd>{InfluencerCurve.format_usdc(@influencer_sim.sell_quote.remaining_reserve)}</dd>
                </div>
              </dl>
              <p :if={is_nil(@influencer_sim.sell_quote)} class="kf-activate__note">
                Set Current Paid Keys to at least {@influencer_sim.trade_size} to quote selling {key_plural(
                  @influencer_sim.trade_size
                )}. Creator Genesis Key #1 is permanently non-sellable.
              </p>
            </div>
          </div>

          <div class="kf-influencer__table-wrap">
            <table id="influencer-sim-checkpoints" class="kf-influencer__table">
              <caption>
                Bonding curve checkpoints for P(s) = Base + Slope · s²
              </caption>
              <thead>
                <tr>
                  <th scope="col">Paid Key</th>
                  <th scope="col">Step (s)</th>
                  <th scope="col">Marginal Price P(s)</th>
                  <th scope="col">Cumulative Reserve R(n)</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={cp <- @influencer_sim.checkpoints}
                  data-checkpoint-key={cp.key_number}
                >
                  <td>Key #{cp.key_number}</td>
                  <td>{cp.step}</td>
                  <td>{cp.price_formatted}</td>
                  <td>{cp.reserve_formatted}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <p id="influencer-graduation-callout" class="kf-activate__paired-notice">
            v2 contracts (<code>KeyfleetInfluencer.sol</code>) audited — Base mainnet factory deployment opening next. Personal Fleets remain free and private unless you explicitly deploy an Influencer Fleet.
          </p>
        </section>

        <AgentReturnKit.access product="keyfleet" command="personal-fleets list">
          Every hour, sync the fleet you own and check its ActiveGraph tasks and Marimo notebook results. <a href="/keyfleet/automations.md">Set up a returning agent</a>.
        </AgentReturnKit.access>
      </main>
    </RegentsWeb.Keyfleet.Layouts.page_frame>
    """
  end
end
