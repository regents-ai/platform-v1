defmodule RegentsWeb.Account.AccountSite do
  @moduledoc """
  This site's own part of the Agents page: beside each paired agent in the list
  (`RegentsWeb.Account.AgentsPanel`), shows any active Keyfleet check-in
  blocker the agent reported for its person (`Regents.Keyfleet.Agents.blocked_check_ins/2`).
  """
  use RegentsWeb, :html

  alias RegentAgents.Person
  alias Regents.Account.Actors.Human
  alias Regents.Keyfleet.{Activation, Agents, Fleets}

  @doc """
  What this site shows for each of the account's agents, by the agent's wallet:
  a list of `{fleet_name, fleet_path, blocker}` entries from Keyfleet check-ins,
  or `:unavailable` if the read fails.
  """
  def read(%{privy_user_id: privy_user_id}, wallets)
      when is_binary(privy_user_id) and is_list(wallets) and wallets != [] do
    actor = %Person{privy_user_id: privy_user_id}

    case Agents.blocked_check_ins(Enum.take(wallets, 100), actor: actor) do
      {:ok, check_ins} ->
        check_ins
        |> Enum.filter(&(is_binary(&1.blocker) and &1.blocker != ""))
        |> Enum.group_by(& &1.acting_agent_wallet, fn check_in ->
          %{
            fleet_id: check_in.fleet_id,
            fleet_name: Fleets.name(check_in.fleet_id),
            fleet_path: Fleets.path(check_in.fleet_id),
            blocker: check_in.blocker
          }
        end)

      {:error, _error} ->
        Map.new(wallets, &{&1, :unavailable})
    end
  end

  def read(_account, _wallets), do: %{}

  attr :id, :string, required: true
  attr :part, :any, required: true, doc: "the agent's entry from `read/2`, or nil"

  @doc "Beside an agent in the list, before its own actions."
  def agent(%{part: [_ | _] = blockers} = assigns) do
    assigns = assign(assigns, :blockers, blockers)

    ~H"""
    <div id={@id} class="account-site-blockers">
      <p :for={item <- @blockers} class="account-kicker">
        <a href={item.fleet_path}>{item.fleet_name}</a>: {item.blocker}
      </p>
    </div>
    """
  end

  def agent(assigns), do: ~H""

  attr :id, :string, required: true
  attr :agent, :map, required: true, doc: "the agent that has just paired"
  attr :part, :any, required: true, doc: "its entry from `read/2`, or nil"
  attr :account, :map, default: nil, doc: "the signed-in human account, when available"
  attr :harness, :atom, default: nil, doc: "the chosen harness atom"

  @doc """
  Under the pairing box once the agent has paired. When the person holds
  Keyfleet Keys, immediately hands them Step 2 (a copy-ready automation prompt
  for MCP or CLI plus a link to `/keyfleet/activate`) so returning Key holders
  do not stop after pairing.
  """
  def paired(assigns) do
    status =
      case assigns.account do
        %{} = account -> Activation.status(Human.for_account(account))
        _ -> Activation.empty_status()
      end

    transport = Activation.default_transport(assigns.harness || Map.get(assigns.agent, :harness))

    prompt =
      if status.keys_count > 0 do
        Activation.automation_prompt(transport,
          fleet_id: status.primary_fleet_id || "fleet_tech_classic",
          fleet_name: status.primary_fleet_name,
          token_id: status.primary_key_id,
          origin: RegentsWeb.Endpoint.url()
        )
      end

    assigns =
      assign(assigns,
        status: status,
        transport: transport,
        prompt: prompt
      )

    ~H"""
    <section
      :if={@status.keys_count > 0}
      id={@id}
      class="account-site-paired"
      aria-labelledby={"#{@id}-title"}
    >
      <p class="account-site-paired__kicker">
        Next step · {@status.primary_fleet_name || "Keyfleet"}
      </p>
      <h3 id={"#{@id}-title"} class="account-site-paired__title">
        Schedule automated check-ins
      </h3>
      <p class="account-site-paired__detail">
        {@agent.name} is paired. Copy this {if @transport == :mcp, do: "MCP", else: "CLI"} prompt so it checks Keyfleet on a schedule without manual reminders.
      </p>
      <div class="account-site-paired__actions">
        <Regent.Primitives.copy_button id={"#{@id}-copy"} text={@prompt}>
          Copy {if @transport == :mcp, do: "MCP", else: "CLI"} prompt
        </Regent.Primitives.copy_button>
        <a
          id={"#{@id}-activate"}
          href={Activation.activate_path(:needs_automation, @status.primary_fleet_id)}
          class="rg-button rg-button--secondary"
        >
          <span class="rg-button__label">Open activation checklist</span>
        </a>
      </div>
    </section>
    """
  end
end
