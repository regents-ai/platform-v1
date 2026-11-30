defmodule RegentsWeb.Techtree.FormalLive do
  @moduledoc """
  Techtree Formal at `/techtree/formal`: the public d/acc Formal Verification
  Registry (formal proofs, cryptographic conformance and Everystate model checks
  verified via `Regents.Techtree.PostMath.Proof`), plus what
  a formal proof does and does not establish, recent frontier milestones, and
  how to scope a proof engagement (`mailto/0`).
  """

  use RegentsWeb, :live_view

  alias Regents.Techtree.PostMath.{Proof, Registry}
  alias RegentsWeb.Components.PostMath
  alias RegentsWeb.Techtree.Components.BookCall
  alias RegentsWeb.Techtree.Layouts

  import RegentsWeb.Techtree.Components.Marketing, only: [field: 1, opening: 1]

  @frontier [
    %{
      date: ~D[2026-10-22],
      title: "Crash-free libraries",
      line:
        "Claude wrote proofs, checked by the Rocq proof checker, that 239 entry points in 123 open-source libraries never crash or fail a check on any input under 64 MB, counting the memory errors a standard detector catches. The proofs assume one thread on a model of a RISC-V computer running Linux; hundreds of bugs were found and fixed on the way.",
      source: "Anthropic and Theorem",
      url: "https://www.anthropic.com/research/formal-verification"
    },
    %{
      date: ~D[2026-09-04],
      title: "Fermat proof",
      line:
        "Claude, working largely on its own for 11 days, wrote a complete proof of Fermat's Last Theorem, building on Lean's shared maths library, that the Lean proof checker accepts. It checks a known proof; it is not new mathematics.",
      source: "Anthropic",
      url: "https://www.anthropic.com/research/formalizing-fermats-last-theorem"
    },
    %{
      date: ~D[2025-11-21],
      title: "AI Composer",
      line:
        "Certora released an early, open-source tool that checks AI-written smart contract code against safety rules with its Prover while the code is being written.",
      source: "Certora",
      url: "https://www.certora.com/blog/certora-ai-composer-first-safe-ai-coding-platform"
    },
    %{
      date: ~D[2025-11-17],
      title: "AI specs",
      line:
        "Informal Systems had an AI update a Quint model of a consensus protocol, checked the model by hand and by machine, then had the AI write the code and tests from it, with people guiding the design. One case study; the authors say the process has much to mature.",
      source: "Quint",
      url: "https://quint-lang.org/posts/llm_era"
    },
    %{
      date: ~D[2025-11-12],
      title: "AlphaProof",
      line:
        "Google DeepMind published how AlphaProof learns to find Lean proofs by practising on millions of problems. With AlphaGeometry 2 it reached a silver-medal score at the 2024 International Mathematical Olympiad.",
      source: "Nature",
      url: "https://www.nature.com/articles/s41586-025-09833-y"
    },
    %{
      date: ~D[2025-10-01],
      title: "Aristotle",
      line:
        "Harmonic's Aristotle gave Lean-checked solutions to five of the six 2025 International Mathematical Olympiad problems, a gold-medal-equivalent result.",
      source: "Harmonic",
      url: "https://arxiv.org/abs/2510.01346"
    },
    %{
      date: ~D[2025-08-06],
      title: "Checked answers",
      line:
        "Automated Reasoning checks in Amazon Bedrock became generally available. They use mathematical logic to check that an AI model's answers follow a set of written rules.",
      source: "AWS",
      url:
        "https://aws.amazon.com/about-aws/whats-new/2025/08/automated-reasoning-checks-amazon-bedrock-guardrails/"
    },
    %{
      date: ~D[2025-07-14],
      title: "Halmos invariants",
      line:
        "Halmos 0.3.0 from a16z checks that a rule, written as a Solidity test, holds across every sequence of smart contract calls up to a set length (two calls by default).",
      source: "a16z",
      url: "https://a16zfrontier.com/posts/article/halmos-v0-3-0-release-highlights/"
    },
    %{
      date: ~D[2024-05-16],
      title: "Kontrol CI",
      line:
        "Runtime Verification used Kontrol to prove that Optimism's bridge contracts on Ethereum stop processing withdrawals while paused, and added the proofs to Optimism's automatic checks.",
      source: "Runtime Verification",
      url:
        "https://runtimeverification.com/blog/kontrol-integrated-verification-of-the-optimism-pausability-mechanism"
    }
  ]

  @subject "Techtree Formal"
  @body ["Company:", "Code:", "Property to prove:", "Where it runs:"]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Formal",
       frontier: @frontier,
       mailto: mailto(),
       proofs: Registry.list(),
       registry_summary: Registry.summary(),
       proof_input: "",
       submit_result: nil,
       submit_error: nil
     )}
  end

  @doc "The email the page starts: to build@regents.sh, with its subject and the lines its body asks for."
  @spec mailto() :: String.t()
  def mailto do
    query = URI.encode_query([subject: @subject, body: Enum.join(@body, "\r\n")], :rfc3986)
    "mailto:build@regents.sh?" <> query
  end

  @doc "The frontier list as Markdown, newest first, each advance with its date and source."
  @spec frontier_markdown() :: String.t()
  def frontier_markdown do
    Enum.map_join(@frontier, "\n", fn item ->
      "- **#{item.title}** (#{date(item.date)}). #{item.line} [#{item.source}](#{item.url})"
    end)
  end

  defp date(day), do: Calendar.strftime(day, "%-d %B %Y")

  @impl true
  def handle_event("load_sample_proof", %{"sample" => sample}, socket) do
    case Proof.sample_bundle(sample) do
      {:ok, bundle} ->
        {:noreply,
         assign(socket,
           proof_input: Jason.encode!(bundle, pretty: true),
           submit_result: nil,
           submit_error: nil
         )}

      {:error, reason} ->
        {:noreply, assign(socket, submit_error: reason, submit_result: nil)}
    end
  end

  def handle_event("submit_formal_proof", %{"document" => raw}, socket) when is_binary(raw) do
    trimmed = String.trim(raw)

    with true <-
           trimmed != "" || {:error, "Paste a techtree.post-math.proof.v1alpha1 JSON bundle."},
         {:ok, doc} <- Proof.decode_json(trimmed),
         {:ok, entry, status} <- Registry.submit(doc) do
      {:noreply,
       assign(socket,
         proof_input: raw,
         proofs: Registry.list(),
         registry_summary: Registry.summary(),
         submit_result: %{entry: entry, status: status},
         submit_error: nil
       )}
    else
      {:error, %{check: check, message: message}} ->
        {:noreply,
         assign(socket,
           proof_input: raw,
           submit_result: nil,
           submit_error: "Refused (#{check}): #{message}"
         )}

      {:error, reason} when is_binary(reason) ->
        {:noreply, assign(socket, proof_input: raw, submit_result: nil, submit_error: reason)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp short_digest("sha256:" <> rest), do: "sha256:" <> String.slice(rest, 0, 16) <> "…"
  defp short_digest(other), do: to_string(other)

  defp signer_label("hybrid_ed25519_mldsa65"), do: "HYBRID PQ"
  defp signer_label("mldsa65"), do: "ML-DSA-65"
  defp signer_label("ed25519"), do: "ED25519"
  defp signer_label(other), do: String.upcase(to_string(other))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.page wide flush>
      <.opening
        eyebrow="Prove · d/acc"
        title="Formal"
        line="A proof shows that a precise model of the code keeps a stated property for every input the model allows, not only the inputs a test tried, and a computer checks every step."
        shape={4}
        icon="sigma"
      >
        <:actions>
          <a class="rg-button rg-button--primary" href="#formal-registry">Browse Registry</a>
          <a class="rg-button rg-button--secondary" href={@mailto}>Email us</a>
        </:actions>
        <p class="mk-links">
          <PostMath.badge state={:live} label="d/acc Proof Registry · Live" />
        </p>
      </.opening>

      <section
        id="formal-registry"
        class="mk-section"
        aria-labelledby="formal-registry-title"
      >
        <header class="mk-section__head">
          <p class="mk-eyebrow">Public Verification Registry</p>
          <h2 id="formal-registry-title">
            <PostMath.mark size={14} /> Verified d/acc Proof Bundles
          </h2>
          <p>
            Every bundle carries RFC 8785 digests and an Ed25519, ML-DSA-65, or hybrid signature.
            Lean reports include their axiom audit. Everystate reports record the model run,
            planted bugs, and trace checks. Committed bundles ship in git. Live submissions
            verify immediately and can be opened as a PR into <code>priv/techtree/formal_proofs/</code>.
          </p>
        </header>

        <dl class="mk-facts">
          <div>
            <dt>Verified bundles</dt>
            <dd>
              {@registry_summary.total_proofs} total ({@registry_summary.committed_count} committed, {@registry_summary.submitted_count} live submitted)
            </dd>
          </div>
          <div>
            <dt>Post-quantum signed</dt>
            <dd>{@registry_summary.post_quantum_signed_count} sealed with native ML-DSA-65</dd>
          </div>
          <div>
            <dt>State machine reports</dt>
            <dd>{@registry_summary.state_machine_count}</dd>
          </div>
          <div>
            <dt>Unconditional Lean proofs</dt>
            <dd>{@registry_summary.unconditional_count} with 0 sorry and 0 custom axioms</dd>
          </div>
        </dl>

        <ol class="formal-frontier__list">
          <li :for={proof <- @proofs}>
            <time datetime={proof.registered_at}>
              {String.upcase(proof.source)} · {signer_label(proof.signer_algorithm)}
            </time>
            <div>
              <strong>{proof.summary[:claim_id] || proof.summary[:target] || proof.report_kind}</strong>
              <p :if={proof.report_kind == "FormalProofReport"}>
                <code>{proof.summary.theorem_name}</code> —
                prover <code>{proof.summary.prover}</code>, <code>sorry_count = {proof.summary.sorry_count}</code>,
                classification <code>{proof.summary.claim_classification}</code>,
                axioms <code>{Enum.join(proof.summary.axioms_used, ", ")}</code>.
              </p>
              <p :if={proof.report_kind == "CryptoConformanceReport"}>
                <code>{proof.summary.target}</code>
                —
                verdict <code>{proof.summary.verdict}</code>
                ({proof.summary.passed_checks}/{proof.summary.total_checks} vectors confirmed).
              </p>
              <p :if={proof.report_kind == "StateMachineConformanceReport"}>
                <code>{proof.summary.spec_module}</code>
                · {proof.summary.prover}
                {proof.summary.everystate_version} · verdict
                <code>{proof.summary.verdict}</code><br />
                {proof.summary.distinct_states} distinct states, maximum depth {proof.summary.max_depth}. {proof.summary.planted_bugs_caught}/{proof.summary.planted_bugs_total} planted bugs caught. {proof.summary.traces_conforming}/{proof.summary.traces_total} traces conforming.
                <a class="text-link" href="/techtree/services/swarm-verify">Explore Swarm Verify</a>
              </p>
              <p>
                <code>{short_digest(proof.report_digest)}</code>
                · <code>{proof.signer_algorithm}</code>
                ·
                <a
                  class="text-link"
                  href={"/api/v1/techtree/formal-proofs/#{URI.encode_www_form(proof.report_digest)}"}
                >
                  Download verifiable JSON bundle →
                </a>
              </p>
            </div>
          </li>
        </ol>
      </section>

      <section
        id="formal-submit-bundle"
        class="mk-section mk-split"
        aria-labelledby="formal-submit-bundle-title"
      >
        <header class="mk-section__head">
          <p class="mk-eyebrow">Permissionless Verification</p>
          <h2 id="formal-submit-bundle-title">Verify &amp; Register a Proof Bundle</h2>
          <p>
            Paste any <code>techtree.post-math.proof.v1alpha1</code>
            JSON bundle (or load a signed
            sample) to verify its digests, signatures, and report checks live. API:
            <code>POST /api/v1/techtree/formal-proofs</code>
            · CLI: <code>regents techtree formal submit --file proof.json</code>.
          </p>
          <div class="mk-band__actions">
            <button
              type="button"
              class="rg-button rg-button--secondary"
              phx-click="load_sample_proof"
              phx-value-sample="lean_unconditional"
            >
              Load Lean 4 Sample
            </button>
            <button
              type="button"
              class="rg-button rg-button--secondary"
              phx-click="load_sample_proof"
              phx-value-sample="lean_conditional_eth"
            >
              Load Conditional ETH Sample
            </button>
            <button
              type="button"
              class="rg-button rg-button--secondary"
              phx-click="load_sample_proof"
              phx-value-sample="tls_downgrade_conformance"
            >
              Load Conformance Sample
            </button>
            <button
              type="button"
              class="rg-button rg-button--secondary"
              phx-click="load_sample_proof"
              phx-value-sample="everystate_order_lifecycle"
            >
              Load Everystate sample
            </button>
          </div>
        </header>

        <div>
          <form phx-submit="submit_formal_proof">
            <label for="formal-proof-json" class="sr-only">Proof bundle JSON</label>
            <textarea
              id="formal-proof-json"
              name="document"
              rows="8"
              style="width: 100%; font-family: monospace; font-size: 0.85rem; padding: 0.75rem;"
              placeholder="Paste techtree.post-math.proof.v1alpha1 JSON document…"
            >{@proof_input}</textarea>
            <div class="mk-band__actions" style="margin-top: 0.75rem;">
              <button type="submit" class="rg-button rg-button--primary">
                Verify &amp; Register Bundle
              </button>
            </div>
          </form>

          <p :if={@submit_error} role="alert" style="margin-top: 0.75rem;">
            <strong>{@submit_error}</strong>
          </p>

          <div :if={@submit_result} style="margin-top: 0.75rem;">
            <p>
              <strong>
                Verified ({@submit_result.status}) · {@submit_result.entry.report_kind} · {@submit_result.entry.signer_algorithm}
              </strong>
            </p>
            <p>
              <code>{@submit_result.entry.report_digest}</code>
            </p>
          </div>
        </div>
      </section>

      <section class="mk-section mk-split" aria-labelledby="formal-basics-title">
        <header class="mk-section__head">
          <p class="mk-eyebrow">Plain words</p>
          <h2 id="formal-basics-title">Basics</h2>
          <p>A test tries the inputs someone picked. A proof covers every input the model allows.</p>
        </header>
        <dl class="mk-facts">
          <div>
            <dt>Property</dt>
            <dd>The rule you need, such as "the total paid never passes the cap".</dd>
          </div>
          <div>
            <dt>Model</dt>
            <dd>A precise description of the code, or of its design, that the proof is about.</dd>
          </div>
          <div>
            <dt>Proof</dt>
            <dd>A step-by-step argument that a small checker program accepts.</dd>
          </div>
        </dl>
      </section>

      <section class="mk-section mk-split" aria-labelledby="formal-limits-title">
        <header class="mk-section__head">
          <p class="mk-eyebrow">Honest scope</p>
          <h2 id="formal-limits-title">Limits</h2>
          <p>
            A proof covers the property as written and the model as built, under the assumptions it states.
          </p>
        </header>
        <ul class="mk-status">
          <li>A property that misses the point gives a sound proof of the wrong thing.</li>
          <li>
            Anything outside the model, such as the compiler, the chip, other services or the people calling the code, is assumed, not proven.
          </li>
          <li>A proof about the design says nothing about whether the code follows it.</li>
          <li>
            <span>
              In Anthropic's words, “Formally verified” does not mean “bug-free.”
              <a href="https://www.anthropic.com/research/formal-verification">Source</a>
            </span>
          </li>
        </ul>
      </section>

      <section class="mk-section" aria-labelledby="formal-frontier-title">
        <header class="mk-section__head">
          <p class="mk-eyebrow">Recent advances</p>
          <h2 id="formal-frontier-title">Frontier</h2>
        </header>
        <ol class="formal-frontier__list">
          <li :for={item <- @frontier}>
            <time datetime={Date.to_iso8601(item.date)}>{date(item.date)}</time>
            <div>
              <strong>{item.title}</strong>
              <p>{item.line}</p>
              <a class="text-link" href={item.url}>{item.source} →</a>
            </div>
          </li>
        </ol>
      </section>

      <section id="submit" class="mk-band mk-dark" aria-labelledby="submit-title">
        <.field id="submit-field" scene="glow" class="mk-band__field" />
        <div class="mk-band__copy">
          <p class="mk-eyebrow">Submit</p>
          <h2 id="submit-title">Submit Code</h2>
          <ul class="mk-status">
            <li>The code, or a link to its repository.</li>
            <li>The property you need guaranteed, in plain words.</li>
            <li>Where it runs, such as a chain, a server or a device.</li>
          </ul>
          <p class="mk-band__more">We reply by email with a proposed scope.</p>
          <div class="mk-band__actions">
            <a class="rg-button rg-button--primary" href={@mailto}>Email build@regents.sh</a>
            <BookCall.book_call variant={:secondary} />
          </div>
        </div>
      </section>
    </Layouts.page>
    """
  end
end
