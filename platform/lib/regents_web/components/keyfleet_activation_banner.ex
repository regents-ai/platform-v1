defmodule RegentsWeb.Components.KeyfleetActivationBanner do
  @moduledoc """
  Shared inline activation strip and Agents-page schedule card for signed-in
  Keyfleet Key holders whose Keys have no paired agent, no active scheduled
  check-ins (or a paused schedule), or idle voting presence.

  Lives under `RegentsWeb.Components` so both `RegentsWeb.Account` (`/account`,
  `/account/agents`), `RegentsWeb` (`/app`), and `RegentsWeb.Keyfleet`
  (`/keyfleet/app`, own Key pages) can render it with clean Boundary direction.
  """
  use RegentsWeb, :html

  alias Regents.Keyfleet.{Activation, Fleets}
  alias Regents.Keyfleet.Fleets.Rules

  attr :id, :string, default: "keyfleet-activation-banner"
  attr :activation, :map, default: nil
  attr :class, :any, default: nil

  def banner(%{activation: %{needs_attention?: true} = act} = assigns) do
    assigns =
      assign(assigns,
        act: act,
        headline: headline(act),
        detail: detail(act),
        cta_label: cta_label(act)
      )

    ~H"""
    <aside
      id={@id}
      class={["kf-activate-banner", @class]}
      data-activation-state={@act.state}
      aria-labelledby={"#{@id}-title"}
    >
      <div class="kf-activate-banner__copy">
        <p class="kf-activate-banner__kicker">
          Keyfleet · {key_count(@act.keys_count)}
          <span :if={@act.primary_fleet_name}>in {@act.primary_fleet_name}</span>
        </p>
        <p id={"#{@id}-title"} class="kf-activate-banner__headline">{@headline}</p>
        <p class="kf-activate-banner__detail">{@detail}</p>
      </div>
      <div class="kf-activate-banner__actions">
        <a id={"#{@id}-cta"} href={@act.activate_path} class="rg-button rg-button--primary">
          <span class="rg-button__label">{@cta_label}</span>
        </a>
        <a
          :if={@act.primary_fleet_path}
          href={@act.primary_fleet_path}
          class="rg-button rg-button--quiet"
        >
          <span class="rg-button__label">Open fleet</span>
        </a>
      </div>
    </aside>
    """
  end

  def banner(assigns), do: ~H""

  attr :id, :string, required: true
  attr :agents, :list, required: true

  @doc "Schedule card rendered on `/account/agents` for unscheduled or paused Keyfleet agents."
  def agents_schedule_card(%{agents: [_ | _]} = assigns) do
    fleet_id = primary_fleet_id(assigns.agents)
    transport = Activation.default_transport(assigns.agents)

    prompt =
      Activation.automation_prompt(transport,
        fleet_id: fleet_id,
        origin: RegentsWeb.Endpoint.url()
      )

    any_paused? = Enum.any?(assigns.agents, &(Map.get(&1, :paused?) == true))

    assigns =
      assign(assigns,
        transport: transport,
        prompt: prompt,
        heading: if(any_paused?, do: "Schedule paused", else: "Schedule"),
        words: schedule_words(assigns.agents, any_paused?),
        activate_path: Activation.activate_path(:needs_automation, fleet_id)
      )

    ~H"""
    <section
      id={@id}
      class="rg-panel schedule-card schedule-card--agents"
      aria-labelledby={"#{@id}-title"}
    >
      <div class="rg-panel__body">
        <header class="schedule-card__head">
          <h2 id={"#{@id}-title"}>{@heading}</h2>
        </header>
        <p class="schedule-card__words">{@words}</p>
        <div class="schedule-card__foot">
          <ul class="schedule-card__agents">
            <li :for={agent <- @agents} data-wallet={agent.wallet} data-fleet={agent.fleet_id}>
              <strong class="schedule-card__name"><bdi>{agent.name}</bdi></strong>
              <.link href={Fleets.path(agent.fleet_id)}>{Fleets.name(agent.fleet_id)}</.link>
              <span class="check-in-status" data-light={agent.light}>{agent.status}</span>
            </li>
          </ul>
          <div class="schedule-card__cta-row">
            <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@prompt}>
              Copy {if @transport == :mcp, do: "MCP", else: "CLI"} prompt
            </Regent.Primitives.copy_button>
            <a href={@activate_path} class="schedule-card__guide">
              MCP / WebMCP / CLI setup →
            </a>
          </div>
        </div>
      </div>
    </section>
    """
  end

  def agents_schedule_card(assigns), do: ~H""

  defp primary_fleet_id([%{fleet_id: fleet_id} | _]), do: fleet_id
  defp primary_fleet_id(_other), do: "fleet_tech_classic"

  defp schedule_words(agents, any_paused?) do
    case {Enum.uniq_by(agents, & &1.wallet), any_paused?} do
      {[_one], true} ->
        "Scheduled check-ins paused: paste this prompt to restart automated check-ins."

      {_more, true} ->
        "Scheduled check-ins paused for your agents: paste this prompt to restart them."

      {[_one], false} ->
        "Your agent isn’t coming back on its own yet: paste this prompt to schedule its check-ins."

      {_more, false} ->
        "Your agents aren’t coming back on their own yet: paste this prompt to schedule their check-ins."
    end
  end

  defp headline(%{state: :needs_agent, idle_keys_count: idle}) when idle > 0,
    do: "#{key_count(idle)} idle with no agent paired."

  defp headline(%{state: :needs_agent}), do: "No agent paired for your Keys yet."

  defp headline(%{state: :needs_automation, paused_agents_count: paused}) when paused > 0,
    do: "Automated Keyfleet check-ins paused."

  defp headline(%{state: :needs_automation}),
    do: "Automated Keyfleet check-ins not scheduled yet."

  defp headline(%{state: :needs_presence, idle_keys_count: idle}),
    do: "#{key_count(idle)} idle — not counting in proposals."

  defp detail(%{state: :needs_agent}),
    do: "Pair an agent and schedule recurring check-ins via MCP, CLI, or WebMCP."

  defp detail(%{state: :needs_automation, paused_agents_count: paused}) when paused > 0,
    do: "Restart your agent's recurring MCP, CLI, or WebMCP check-ins and wake idle Keys."

  defp detail(%{state: :needs_automation}),
    do:
      "Copy a ready-to-paste schedule prompt for MCP, CLI, or WebMCP so your agent checks in automatically."

  defp detail(%{state: :needs_presence}),
    do: "Your agent schedule is running. Mark your idle Keys present in one wallet press."

  defp cta_label(%{state: :needs_agent}), do: "Pair & automate"

  defp cta_label(%{state: :needs_automation, paused_agents_count: paused}) when paused > 0,
    do: "Resume check-ins"

  defp cta_label(%{state: :needs_automation}), do: "Schedule check-ins"
  defp cta_label(%{state: :needs_presence}), do: "Mark present"

  defp key_count(1), do: "1 Key"
  defp key_count(n), do: "#{Rules.grouped(n)} Keys"
end
