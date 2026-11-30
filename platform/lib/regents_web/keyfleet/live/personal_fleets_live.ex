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
  alias RegentsWeb.Account.Identity
  alias RegentsWeb.Components.AgentReturnKit
  alias RegentsWeb.Keyfleet.{PublicDocuments, ShellLive}

  @impl true
  def mount(_params, _session, socket) do
    account = Identity.current_account(socket.assigns.access_context)

    if connected?(socket) && account do
      Phoenix.PubSub.subscribe(Regents.PubSub, Fleets.personal_topic(account.id))
    end

    {:ok,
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
     |> load_fleets()}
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

  @impl true
  def render(assigns) do
    actor = ShellLive.human_actor(%{assigns: assigns})

    assigns =
      assign(assigns,
        actor: actor,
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
        <AgentReturnKit.access product="keyfleet" command="personal-fleets list">
          Every hour, sync the fleet you own and check its ActiveGraph tasks and Marimo notebook results. <a href="/keyfleet/automations.md">Set up a returning agent</a>.
        </AgentReturnKit.access>
      </main>
    </RegentsWeb.Keyfleet.Layouts.page_frame>
    """
  end
end
