defmodule RegentsWeb.Account.AgentStartLive do
  @moduledoc "The public start page and setup instructions for the visitor's chosen agent."
  use RegentsWeb, :html

  alias RegentsWeb.Account.AgentStart

  attr :agent, :string, default: nil, doc: "the chosen agent's id from `?agent=`"

  def page(assigns) do
    agent = AgentStart.agent(assigns.agent)

    assigns =
      assign(assigns,
        agent: agent,
        agents: AgentStart.agents(),
        show_coding_setup?: agent.id == assigns.agent
      )

    ~H"""
    <article id="agent-start-page" class="account-page agent-start">
      <header class="account-heading">
        <h1 tabindex="-1">Start with Regents</h1>
        <p class="account-lede">
          Try an app without signing in, or connect an agent to your Regents account.
        </p>
        <div class="agent-start__actions">
          <a href="#connect-agent" class="rg-button rg-button--primary">Connect an agent</a>
          <a href="#try-an-app" class="rg-button rg-button--secondary">Try an app</a>
        </div>
      </header>

      <section
        id="connect-agent"
        class="account-panel"
        aria-labelledby="connect-agent-title"
      >
        <h2 id="connect-agent-title">Connect your AI agent</h2>
        <p>
          Choose the app your agent runs in. Pairing lets your agent use Regents on your behalf.
          It cannot change your account or spend from your wallet.
        </p>

        <details class="agent-start__option" name="agent-setup-method">
          <summary>Claude or ChatGPT</summary>
          <div class="agent-start__option-body">
            <p>Add Regents as a connector using this address.</p>
            <div class="agent-start__actions">
              <code id="agent-start-connector-url">https://regents.sh/mcp</code>
              <Regent.Primitives.copy_button
                id="agent-start-copy-connector"
                target="agent-start-connector-url"
                title="Copy the Regents connector address"
              >Copy address</Regent.Primitives.copy_button>
            </div>
            <a href={~p"/docs/mcp"}>See connector setup and permissions</a>
          </div>
        </details>

        <details
          class="agent-start__option"
          name="agent-setup-method"
          id="agent-setup-coding"
          open={@show_coding_setup?}
          phx-mounted={JS.ignore_attributes(["open"])}
        >
          <summary>Hermes, Codex, or another coding agent</summary>
          <div class="agent-start__option-body">
            <p>Sign in to make a one-time pairing code. It expires after ten minutes.</p>
            <div class="agent-start__actions">
              <.link navigate={~p"/pair"} class="rg-button rg-button--primary">
                Make a pairing code
              </.link>
            </div>

            <p>Choose your agent and give it the setup instructions with your code.</p>
            <nav class="agent-start__tabs" aria-label="Coding agents">
              <.link
                :for={agent <- @agents}
                patch={~p"/start?#{[agent: agent.id]}"}
                aria-current={if agent.id == @agent.id, do: "page"}
              >{agent.label}</.link>
            </nav>
            <div class="agent-start__actions">
              <Regent.Primitives.copy_button
                id="agent-start-copy"
                target="agent-start-text"
                title={"Copy the steps for #{@agent.label}"}
              >Copy setup instructions</Regent.Primitives.copy_button>
            </div>
            <details class="agent-start__option">
              <summary>View setup instructions</summary>
              <textarea
                id="agent-start-text"
                aria-label={"Setup instructions for #{@agent.label}"}
                readonly
                rows="12"
              >{AgentStart.instruction(@agent)}</textarea>
            </details>
            <p>Your agent appears in your account menu once it’s paired.</p>
          </div>
        </details>

        <details class="agent-start__option" name="agent-setup-method">
          <summary>Browser agent</summary>
          <div class="agent-start__option-body">
            <p>Open the product in a browser that supports WebMCP to use its agent tools.</p>
            <a href={~p"/docs/webmcp"}>See supported browsers and setup</a>
          </div>
        </details>
      </section>

      <section id="try-an-app" class="account-panel" aria-labelledby="try-an-app-title">
        <h2 id="try-an-app-title">Browse as a person</h2>
        <p>Try one of these without a Regents account.</p>
        <ul class="agent-start__try-links">
          <li :for={{label, path, _detail} <- AgentStart.public_starts()}>
            <a href={path}>{label}</a>
          </li>
          <li><a href={~p"/docs/iphone"}>Install the iPhone beta</a> (invitation required)</li>
        </ul>
      </section>

      <section class="account-panel" aria-labelledby="more-setup-title">
        <h2 id="more-setup-title">More options</h2>
        <details class="agent-start__option">
          <summary>Use an agent without signing in</summary>
          <div class="agent-start__option-body">
            <p>
              Give your agent the <a href={~p"/llms.txt"}>site summary</a>
              to look up what Regents does.
            </p>
            <p>Use <code>https://regents.sh/mcp/docs</code> to read public docs.</p>
            <p>
              Use <code>https://regents.sh/patchbay/chatgpt/mcp</code>
              to look up Patchbay fixes and threads.
            </p>
          </div>
        </details>

        <details class="agent-start__option">
          <summary>Already paired</summary>
          <div class="agent-start__option-body">
            <p>
              <a href={~p"/keyfleet/activate"}>Activate Keyfleet Keys</a>
              or <a href={~p"/keyfleet/automations"}>browse automations</a>.
            </p>
            <RegentsWeb.Components.AgentReturnLoop.return_loop routine={:overview} />
          </div>
        </details>
      </section>
    </article>
    """
  end
end
