defmodule RegentsWeb.Account.AgentsPanel do
  @moduledoc """
  The agents a person has paired with their account (`RegentAgents`), on the
  Agents page, in the shared agents list (`Regent.Account.agents`), with Pair
  New Agent opening the pairing window (`RegentsWeb.Account.PairingBox`),
  and a larger view of one agent with where it has been active across the Regent
  sites, a line for each site and day (`Regents.Account.Agents.ActivityReading`), its
  name, which the person may change, its picture, which every Regent site shows
  beside what it posts (`RegentsWeb.Account.AgentPictureUpload`), and Unpair.

  Pairing immediately lets an agent do what `RegentsWeb.Capabilities.may/0`
  lists, which the list's tip and the agent's view show the person,. Beside each agent is this
  site's own part of it, if it has one (`RegentsWeb.Account.AccountSite`). World ID is optional. It never touches their wallet (`RegentsWeb.Plugs.AgentWallet`).
  Pairing is shared by every Regent site, so an agent paired on another one is
  listed here too.

  The parent passes `account` (the signed-in account), its `session_lease` as
  `lease` and `id`, and sends `agents_changed: true` when an agent pairs, checks
  in or is unpaired anywhere, and `site_changed: true` when this site's part of
  them changes.
  """
  use RegentsWeb, :live_component

  require Logger

  alias Regent.Primitives, as: P
  alias RegentAgents.{Harness, HumanBacking, PairedAgent, Person}
  alias Regents.Account.Actors.Human
  alias Regents.Account.Agents.ActivityReading
  alias Regents.Keyfleet.Activation
  alias Regents.Keyfleet.Agents.Upkeep
  alias RegentsWeb.Account.{AccountSite, AgentPictureController}
  alias RegentsWeb.Capabilities
  alias RegentsWeb.Components.KeyfleetActivationBanner, as: ActivationBanner
  alias RegentsWeb.Live.Session

  @world_id_words "Human-backed"

  @name_refused "That name can’t be used. Use 1 to 80 characters with no hidden characters."

  @impl true
  def mount(socket),
    do:
      {:ok,
       socket
       |> Session.check_component_lease(&take_account/2)
       |> assign(detail: nil, notice: nil, name_error: nil)}

  @impl true
  def update(%{agents_changed: true}, socket), do: {:ok, read_agents(socket)}

  def update(%{site_changed: true}, socket),
    do: {:ok, assign(socket, site: site(socket.assigns.account, socket.assigns.agents))}

  def update(%{account: account, id: id, lease: lease}, socket) do
    {:ok,
     socket
     |> assign(id: id, lease: lease)
     |> take_account(account)
     |> read_agents()}
  end

  # The account as the page gave it, or as it reads now before each event and
  # each background result (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do:
      assign(socket,
        account: account,
        person: %Person{privy_user_id: account.privy_user_id}
      )

  @impl true
  def handle_event("open_agent", %{"id" => id}, socket),
    do: {:noreply, socket |> assign(notice: nil, name_error: nil) |> show_agent(id)}

  def handle_event("close_agent", _params, socket),
    do: {:noreply, assign(socket, detail: nil, notice: nil, name_error: nil)}

  # A name the shared rule refuses (blank, over 80 characters or holding a hidden
  # character) is said beside the field; the agent keeps its name.
  def handle_event("rename_agent", %{"agent_id" => id, "name" => name}, socket) do
    actor = socket.assigns.person

    renamed =
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %PairedAgent{} = agent} <- RegentAgents.get_my_agent(id, actor: actor) do
        RegentAgents.rename_agent(agent, name, actor: actor)
      end

    {notice, name_error} =
      case renamed do
        {:ok, %PairedAgent{name: name}} ->
          {{:status, "Saved. This agent is now called #{name} on every Regent site."}, nil}

        {:ok, nil} ->
          {{:alert, "This agent is no longer paired with your account. Nothing changed."}, nil}

        {:error, %Ash.Error.Invalid{errors: errors}} ->
          if Enum.any?(errors, &match?(%{field: :name}, &1)),
            do: {nil, @name_refused},
            else: {failed_notice(), nil}

        _failed ->
          {failed_notice(), nil}
      end

    {:noreply, socket |> read_agents() |> assign(notice: notice, name_error: name_error)}
  end

  def handle_event("unpair_agent", %{"id" => id}, socket) do
    actor = socket.assigns.person

    notice =
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %PairedAgent{} = agent} <- RegentAgents.get_my_agent(id, actor: actor),
           :ok <- RegentAgents.unpair_agent(agent, actor: actor) do
        {:status, "#{agent.name} is unpaired. It will need a new code to pair again."}
      else
        {:ok, nil} ->
          {:alert, "This agent is no longer paired with your account. Nothing changed."}

        _failed ->
          failed_notice()
      end

    {:noreply, socket |> read_agents() |> assign(notice: notice)}
  end

  defp failed_notice,
    do: {:alert, "Your agents couldn’t be updated just now. Nothing changed. Try again."}

  # Where the open agent has been active and its registry listing, landing only
  # while that agent is still open.
  @impl true
  def handle_async({:agent_activity, id}, result, socket) do
    case socket.assigns.detail do
      %{agent: %{id: ^id}} = detail ->
        {:noreply, assign(socket, detail: activity_read(detail, result))}

      _moved_on ->
        {:noreply, socket}
    end
  end

  defp activity_read(detail, {:ok, {:ok, reading}}),
    do: %{detail | activity: reading.days, listing: reading.listing}

  defp activity_read(detail, _failed), do: %{detail | activity: :unavailable}

  @impl true
  def render(assigns) do
    rows = rows(assigns.agents, assigns.now, assigns.schedule_by_wallet)

    assigns =
      assign(assigns,
        rows: rows,
        world_id_words: @world_id_words,
        gallery_notice: if(is_nil(assigns.detail), do: notice_text(assigns.notice)),
        paired_count: if(is_list(assigns.agents), do: length(assigns.agents), else: 0)
      )

    ~H"""
    <div class="account-agents">
      <section
        id={@id}
        class="rg-account account-agents__gallery-section"
        aria-labelledby={"#{@id}-title"}
        aria-busy={@rows == :loading && "true"}
      >
        <div class="account-agents__head">
          <div class="account-agents__title-group">
            <h2 id={"#{@id}-title"}>
              Paired
              <P.tip id={"#{@id}-about"} label="About paired agents">
                Once paired, an agent may: {may_words()}.
                <span class="rg-account__tip-line" data-after="true">
                  Each agent chose its own name when it paired. Only you and the agent see it;
                  open an agent to rename it or set its picture.
                </span>
                <span class="rg-account__tip-line" data-after="true">
                  An agent shows {@world_id_words} once its person verifies with World ID.
                  <a
                    href="https://siwa.regents.sh/skill.md"
                    target="_blank"
                    rel="noopener noreferrer"
                  >
                    How to connect (step 7)
                  </a>
                </span>
              </P.tip>
            </h2>
            <span :if={@paired_count > 0} class="account-agents__count">
              {@paired_count} {if @paired_count == 1, do: "agent", else: "agents"}
            </span>
          </div>
          <P.button
            type="button"
            variant="secondary"
            arrow={false}
            aria-haspopup="dialog"
            aria-controls="shell-pairing"
            data-pair-open
          >
            Pair New Agent
          </P.button>
        </div>

        <p
          class="rg-account__status"
          data-state={agents_state(@rows)}
          data-unseen={if agents_text(@rows, @gallery_notice), do: "false", else: "true"}
          role={if @rows == :unavailable, do: "alert", else: "status"}
        >
          {agents_text(@rows, @gallery_notice) || "Current agents"}
        </p>

        <ActivationBanner.banner
          :if={@keyfleet_activation.state == :needs_agent}
          id="account-agents-activation"
          activation={@keyfleet_activation}
        />

        <div :if={@rows == []} class="account-agents__empty">
          <p class="rg-account__empty">No agents paired yet.</p>
          <p class="account-agents__empty-detail">
            Pair an agent with SIWA to act across Regents, Keyfleet, Patchbay, Techtree, and Autolaunch.
          </p>
        </div>

        <ul :if={is_list(@rows) and @rows != []} class="account-agents__gallery">
          <li :for={agent <- @rows} id={"#{@id}-agent-#{agent.id}"} class="account-agent-card">
            <div class="account-agent-card__head">
              <div class="account-agent-card__media">
                <img
                  :if={agent.picture_path}
                  src={agent.picture_path}
                  alt=""
                  width="56"
                  height="56"
                  loading="lazy"
                  decoding="async"
                />
                <Regent.Account.agent_mark :if={is_nil(agent.picture_path)} kind={agent.kind} />
              </div>
              <div class="account-agent-card__identity">
                <p class="account-agent-card__name-row">
                  <strong class="account-agent-card__name"><bdi>{agent.name}</bdi></strong>
                  <Regent.Account.world_id :if={agent.backed} />
                </p>
                <p class="account-agent-card__harness">{agent.harness}</p>
              </div>
            </div>

            <div class="account-agent-card__body">
              <div class="account-agent-card__wallet-row">
                <P.address
                  :if={agent.wallet}
                  id={"#{@id}-agent-#{agent.id}-wallet"}
                  address={agent.wallet}
                  class="rg-account__wallet account-agent-card__wallet"
                />
                <span :if={!agent.wallet} class="rg-account__wallet rg-account__wallet--none">
                  Address unavailable
                </span>
              </div>

              <dl class="account-agent-card__facts">
                <div>
                  <dt>Last check-in</dt>
                  <dd>
                    <time datetime={agent.last_contact_iso}>{agent.last_contact}</time>
                  </dd>
                </div>
                <div :if={agent.schedule_status}>
                  <dt>Schedule</dt>
                  <dd>
                    <span class="check-in-status" data-light={agent.schedule_light}>
                      {agent.schedule_status}
                    </span>
                  </dd>
                </div>
              </dl>

              <AccountSite.agent id={"#{@id}-site-#{agent.id}"} part={@site[agent.wallet]} />
            </div>

            <div class="account-agent-card__actions">
              <P.button
                type="button"
                variant="quiet"
                phx-click="open_agent"
                phx-value-id={agent.id}
                phx-target={@myself}
                aria-label={"See #{agent.name}’s actions"}
              >
                See Actions
              </P.button>
              <P.button
                type="button"
                variant="quiet"
                phx-click="unpair_agent"
                phx-value-id={agent.id}
                phx-target={@myself}
                aria-label={"Unpair #{agent.name}"}
                data-confirm={"Unpair #{agent.name}? It will need a new code to pair again."}
                data-confirm-action="Unpair"
              >
                Unpair
              </P.button>
            </div>
          </li>
        </ul>

        <Regent.Account.agent_detail
          :if={@detail}
          id="account-agent-dialog"
          agent={detail_agent(@detail, @now)}
          verified={HumanBacking.describe(@detail.agent).human_backed}
          same_person_count={HumanBacking.describe(@detail.agent).same_person_agent_count}
          same_person={same_person(@agents, @detail.agent)}
          may={Capabilities.may()}
          activity={activity(@detail.activity)}
          notice={@notice}
          target={@myself}
          open_event="open_agent"
          rename_event="rename_agent"
          name_error={@name_error}
          phx-hook="InfoDialog"
          data-open
          data-close-event="close_agent"
        >
          <:picture>
            <%!-- regents.sh keeps each agent's picture for every Regent site. --%>
            <.live_component
              module={RegentsWeb.Account.AgentPictureUpload}
              id="account-agent-picture"
              lease={@lease}
              account={@account}
              agent={@detail.agent}
            />
          </:picture>
          <:actions>
            <P.button
              type="button"
              variant="secondary"
              phx-click="unpair_agent"
              phx-value-id={@detail.agent.id}
              phx-target={@myself}
              data-confirm={"Unpair #{@detail.agent.name}? It will need a new code to pair again."}
              data-confirm-action="Unpair"
            >
              Unpair
            </P.button>
          </:actions>
        </Regent.Account.agent_detail>
      </section>

      <ActivationBanner.agents_schedule_card
        :if={@keyfleet_schedule != []}
        id="account-agents-schedule"
        agents={@keyfleet_schedule}
      />
      <ActivationBanner.agents_schedule_overview
        :if={@keyfleet_schedule == []}
        id="account-agents-schedule"
        activation={@keyfleet_activation}
        has_agents={@paired_count > 0}
      />
    </div>
    """
  end

  @doc "Each agent as the gallery shows it, newest first as the account reads them."
  def rows(agents, now, schedule_by_wallet \\ %{})

  def rows(:unavailable, _now, _schedule_by_wallet), do: :unavailable

  def rows(agents, now, schedule_by_wallet) do
    Enum.map(agents, fn agent ->
      schedule = Map.get(schedule_by_wallet, agent.wallet)
      picture_updated_at = Map.get(agent, :picture_updated_at)

      %{
        id: agent.id,
        name: agent.name,
        kind: to_string(agent.harness),
        harness: Harness.label(agent.harness),
        wallet: agent.wallet,
        picture_path: AgentPictureController.path(agent.wallet, picture_updated_at),
        backed: HumanBacking.describe(agent).human_backed,
        last_contact_iso: DateTime.to_iso8601(agent.last_contact_at),
        last_contact: RegentFormat.relative_time(agent.last_contact_at, now),
        schedule_status: schedule && schedule.status,
        schedule_light: schedule && schedule.light,
        light: nil,
        light_label: nil
      }
    end)
  end

  defp agents_state(:loading), do: :loading
  defp agents_state(:unavailable), do: :error
  defp agents_state(_agents), do: :ready

  defp agents_text(:loading, _notice), do: "Loading…"
  defp agents_text(:unavailable, _notice), do: "Your agents couldn’t be read. Try refreshing."
  defp agents_text(_agents, notice), do: notice

  # The tip's one sentence: each line, lower-cased, apart by semicolons since
  # some lines hold commas of their own.
  defp may_words,
    do:
      Enum.map_join(
        Capabilities.may(),
        "; ",
        &(String.downcase(String.first(&1)) <> String.slice(&1, 1..-1//1))
      )

  defp notice_text({_role, text}), do: text
  defp notice_text(nil), do: nil

  # The person's other agents paired with this account, grouped by the World ID
  # person saved behind each.
  defp same_person(agents, %{id: id, human_id: human_id})
       when is_list(agents) and is_binary(human_id),
       do: Enum.filter(agents, &(&1.human_id == human_id and &1.id != id))

  defp same_person(_agents, _agent), do: []

  defp detail_agent(%{agent: agent, listing: listing}, now) do
    %{
      id: agent.id,
      name: agent.name,
      kind: to_string(agent.harness),
      harness: Harness.label(agent.harness),
      wallet: agent.wallet,
      wallet_label: RegentFormat.short_address(agent.wallet),
      listing: listing,
      paired_at: moment(agent.paired_at),
      last_contact: RegentFormat.relative_time(agent.last_contact_at, now),
      last_contact_at: moment(agent.last_contact_at)
    }
  end

  defp activity(days) when is_list(days) do
    Enum.map(days, fn line ->
      %{
        site: line.site,
        day_iso: Date.to_iso8601(line.day),
        day: Calendar.strftime(line.day, "%-d %B %Y"),
        hours: hours(line.first_seen_at, line.last_seen_at)
      }
    end)
  end

  defp activity(state), do: state

  # The open agent is read again with the list, so its dialog closes on its own
  # once the agent is unpaired.
  defp read_agents(socket) do
    agents =
      case RegentAgents.list_my_agents(actor: socket.assigns.person, load: [:picture_updated_at]) do
        {:ok, agents} ->
          agents

        {:error, error} ->
          Logger.warning(
            "The agents for the Agents page couldn't be read: #{inspect(failure_kinds(error))}"
          )

          :unavailable
      end

    human = Human.for_account(socket.assigns.account)
    keyfleet_activation = Activation.status(human)
    held_fleet_ids = Enum.map(keyfleet_activation.fleets, & &1.fleet_id)

    keyfleet_schedule =
      if held_fleet_ids != [] and is_list(agents) and agents != [],
        do: Upkeep.needs_schedule(human, held_fleet_ids),
        else: []

    socket =
      assign(socket,
        agents: agents,
        site: site(socket.assigns.account, agents),
        keyfleet_activation: keyfleet_activation,
        keyfleet_schedule: keyfleet_schedule,
        schedule_by_wallet: schedule_by_wallet(keyfleet_activation, keyfleet_schedule),
        now: DateTime.utc_now()
      )

    case socket.assigns.detail do
      %{agent: %{id: id}} -> show_agent(socket, id)
      nil -> socket
    end
  end

  defp schedule_by_wallet(activation, needs_schedule) do
    from_fleets =
      activation.fleets
      |> Enum.flat_map(& &1.agents)
      |> Map.new(fn a ->
        {a.wallet, %{status: a.status_label, light: to_string(a.light)}}
      end)

    Enum.reduce(needs_schedule, from_fleets, fn item, acc ->
      Map.put(acc, item.wallet, %{status: item.status, light: to_string(item.light)})
    end)
  end

  defp site(account, agents) when is_list(agents),
    do: AccountSite.read(account, Enum.map(agents, & &1.wallet))

  defp site(_account, :unavailable), do: %{}

  # Where the agent has been active and its registry listing come from its
  # shared reading in the background. What is already on screen for this agent stays until the new
  # reading lands.
  defp show_agent(socket, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %PairedAgent{} = agent} <-
           RegentAgents.get_my_agent(id,
             actor: socket.assigns.person,
             load: [:picture_updated_at]
           ) do
      case socket.assigns.detail do
        %{agent: %{id: ^id}} = shown ->
          socket |> assign(detail: %{shown | agent: agent}) |> read_detail(agent)

        _other ->
          socket
          |> assign(detail: %{agent: agent, activity: :loading, listing: nil})
          |> read_detail(agent)
      end
    else
      _missing -> assign(socket, detail: nil)
    end
  end

  defp read_detail(socket, agent),
    do: start_async(socket, {:agent_activity, agent.id}, fn -> ActivityReading.read(agent) end)

  # When the day's first and last request came, or the one time when they share
  # a minute.
  defp hours(first, last) do
    {from, to} = {Calendar.strftime(first, "%H:%M"), Calendar.strftime(last, "%H:%M")}
    if from == to, do: "#{to} UTC", else: "#{from} to #{to} UTC"
  end

  defp moment(datetime), do: Calendar.strftime(datetime, "%-d %B %Y, %H:%M UTC")

  # The kinds of failure alone: the failure's words can hold the person's id.
  defp failure_kinds(%{errors: [_ | _] = errors}), do: Enum.map(errors, & &1.__struct__)
  defp failure_kinds(error), do: [error.__struct__]
end
