defmodule RegentsWeb.Techtree.Components.SwarmVerifyPlayground do
  @moduledoc "The browser controls for Swarm Verify's local Everystate checker."
  use Phoenix.Component

  alias RegentsWeb.Techtree.SwarmVerifySpecs

  @doc "Renders the checker with its models and trace examples for offline use."
  def playground(assigns) do
    assigns = assign(assigns, :specs, SwarmVerifySpecs.all())

    ~H"""
    <section
      id="swarm-verify-playground"
      class="mk-section sv-playground"
      aria-labelledby="sv-title"
      phx-hook="SwarmVerifyPlayground"
      phx-update="ignore"
      data-specs={Jason.encode!(@specs)}
    >
      <header class="mk-section__head">
        <h2 id="sv-title">Verification playground</h2>
        <p>
          Switch off a guard to find the shortest path to a broken invariant, or replay
          a recorded trace. Everystate runs both checks in your browser.
        </p>
      </header>
      <noscript><p>Enable JavaScript to run the checker and edit traces.</p></noscript>
      <Regent.Structure.panel class="sv-panel rg-panel__body">
        <div class="sv-tabs" role="tablist" aria-label="Verification mode">
          <button
            type="button"
            id="sv-tab-model"
            role="tab"
            aria-selected="true"
            aria-controls="sv-model"
          >
            Model Check
          </button>
          <button
            type="button"
            id="sv-tab-conform"
            role="tab"
            aria-selected="false"
            aria-controls="sv-conform"
            tabindex="-1"
          >
            Trace Conformance
          </button>
        </div>
        <div class="sv-layout">
          <div class="sv-settings">
            <label for="sv-spec">Specification</label>
            <select id="sv-spec">
              <option :for={spec <- @specs} value={spec.root}>{spec.root}</option>
            </select>
            <fieldset
              :for={{spec, i} <- Enum.with_index(@specs)}
              data-guards={spec.root}
              hidden={i != 0}
            >
              <legend>Safety guards</legend>
              <label :for={guard <- spec.guards} for={"sv-guard-#{guard.name}"} class="sv-guard">
                <input id={"sv-guard-#{guard.name}"} type="checkbox" value={guard.name} checked />
                <span><code>{guard.name}</code><small>{guard.label}</small></span>
              </label>
            </fieldset>
          </div>
          <div class="sv-workspace">
            <div id="sv-model" role="tabpanel" aria-labelledby="sv-tab-model">
              <h3>Explore every reachable state</h3>
              <p>Check the model’s invariants with the selected guards.</p>
              <button type="button" class="rg-button" data-run disabled>Run Everystate (WASM)</button>
            </div>
            <div id="sv-conform" role="tabpanel" aria-labelledby="sv-tab-conform" hidden>
              <h3>Replay an observed run</h3>
              <div class="sv-presets" role="group" aria-label="Load a trace">
                <button type="button" class="rg-button rg-button--secondary" data-preset="valid">
                  Load valid trace
                </button>
                <button type="button" class="rg-button rg-button--secondary" data-preset="bug">
                  Load planted bug
                </button>
              </div>
              <label for="sv-jsonl">Trace (JSONL)</label>
              <textarea id="sv-jsonl" rows="7" wrap="off" spellcheck="false" autocapitalize="off"></textarea>
              <button type="button" class="rg-button" data-run disabled>Check Conformance</button>
            </div>
            <details class="sv-source">
              <summary>View TLA+ specification</summary>
              <pre tabindex="0" aria-label="TLA+ specification"><code data-source>{hd(@specs).tla}</code></pre>
            </details>
          </div>
        </div>
        <div class="sv-output">
          <div class="sv-result-head">
            <h3>Result</h3>
            <span id="sv-status" role="status" aria-live="polite" aria-atomic="true"></span>
          </div>
          <dl class="sv-metrics" aria-label="Run measurements"></dl>
          <div id="sv-details"></div>
        </div>
      </Regent.Structure.panel>
    </section>
    """
  end
end
