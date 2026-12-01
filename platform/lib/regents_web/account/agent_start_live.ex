defmodule RegentsWeb.Account.AgentStartLive do
  @moduledoc "The `/start` page: how a person connects their agent, one tab per agent."
  use RegentsWeb, :html

  alias RegentsWeb.Account.AgentStart

  attr :agent, :string, default: nil, doc: "the chosen agent's id from `?agent=`"

  def page(assigns) do
    assigns = assign(assigns, agent: AgentStart.agent(assigns.agent), agents: AgentStart.agents())

    ~H"""
    <article id="agent-start-page" class="account-page agent-start">
      <header class="account-heading">
        <p class="account-kicker">Start here</p>
        <h1 tabindex="-1">Start with Regents</h1>
        <p class="account-lede">
          Explore the apps directly in your browser, or connect an AI agent (Claude, ChatGPT, coding CLI, or browser) to read your account and use product tools. Connected agents can never spend from your wallet or change your account.
        </p>
      </header>

      <section class="account-panel agent-start__fork" aria-labelledby="agent-start-fork-title">
        <h2 id="agent-start-fork-title">Choose how you’re starting</h2>
        <div class="agent-start__fork-grid">
          <div class="agent-start__fork-card">
            <p class="agent-start__fork-kicker">Human · Browser &amp; Mac</p>
            <h3>Browse as a person</h3>
            <p>Jump straight in with zero command-line setup.</p>
            <ul class="agent-start__fork-links">
              <li><a href="/cloak">Cloak</a> — private local &amp; cloud AI app for Mac</li>
              <li>
                <a href="/keyfleet/personal">Keyfleet Personal Fleets</a>
                — free private workspace for your agents
              </li>
              <li>
                <a href="/patchbay/app">Patchbay</a> — live x402 paid APIs &amp; CVE security feed
              </li>
              <li><a href="/app">App Overview</a> — see how all five products fit together</li>
            </ul>
          </div>
          <div class="agent-start__fork-card">
            <p class="agent-start__fork-kicker">Agent · MCP · CLI · WebMCP</p>
            <h3>Connect your AI agent</h3>
            <p>Three equal ways to connect, all backed by the same endpoints.</p>
            <ul class="agent-start__fork-links">
              <li>
                <strong>Claude / ChatGPT (Hosted MCP):</strong>
                add <code>https://regents.sh/mcp</code>
                (or product-scoped <code>/mcp/keyfleet</code>, <code>/mcp/patchbay</code>)
              </li>
              <li>
                <strong>Coding CLI:</strong>
                pick Hermes, Codex, or another agent below to copy its prompt
              </li>
              <li>
                <strong>Browser (WebMCP):</strong> open any product page in a WebMCP-enabled browser
              </li>
              <li>
                <strong>Keyfleet holder?</strong> <a href="/keyfleet/activate">Activate Keys</a>
                or browse <a href="/keyfleet/automations">Automations</a>
              </li>
            </ul>
          </div>
        </div>
      </section>

      <section class="account-panel agent-start__handoff" aria-labelledby="agent-start-give">
        <nav class="agent-start__tabs" aria-label="Agents">
          <.link
            :for={agent <- @agents}
            patch={~p"/start?#{[agent: agent.id]}"}
            aria-current={if agent.id == @agent.id, do: "page"}
          >{agent.label}</.link>
        </nav>
        <div class="agent-start__head">
          <label id="agent-start-give" for="agent-start-text">Agent prompt</label>
          <Regent.Primitives.copy_button
            id="agent-start-copy"
            target="agent-start-text"
            title={"Copy the steps for #{@agent.label}"}
          >Copy</Regent.Primitives.copy_button>
        </div>
        <textarea id="agent-start-text" readonly rows="16">{AgentStart.instruction(@agent)}</textarea>
      </section>

      <section class="account-panel" aria-labelledby="agent-start-steps-title">
        <h2 id="agent-start-steps-title">Steps</h2>
        <ol class="agent-start__steps">
          <li>
            <h3>Make a code</h3>
            <p>
              Sign in, then open Pair New Agent and choose your agent. The code works once, for ten minutes.
            </p>
            <.link navigate={~p"/pair"}>Pair New Agent</.link>
          </li>
          <li>
            <h3>Your agent pairs</h3>
            <p>It shows in your account menu under its name.</p>
          </li>
          <li>
            <h3>It reads for you</h3>
            <p>Your account, names, Points and staking.</p>
          </li>
        </ol>
      </section>
      <RegentsWeb.Components.AgentReturnLoop.return_loop routine={:overview} />
    </article>
    """
  end
end
