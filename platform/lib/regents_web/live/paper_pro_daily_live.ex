defmodule RegentsWeb.PaperProDailyLive do
  @moduledoc "The Paper Pro Daily page in the product shell; `RegentsWeb.ShellLive.PaperProDaily` keeps its feed."
  use Phoenix.Component

  alias Phoenix.LiveView.JS

  @analysis_prompt """
  Please read and analyze this paper in full: [paper link]

  After your review, write the following responses. Keep your ideas concise and result-backed from the paper.

  1. General ideation on the impact and Importance of the paper
  2. Specific ideation related to the Regents Labs products (regents.sh and related web platforms), and any connections to agentic research, agentic science, agentic commerce, agentic onchain finance, and AI swarms/fleets.
  3. Any negative issues or problems you see in the results, methodology or experiments in the paper.
  4. The next steps you would research or test in order to extend the results of the paper, either new directions of research, or to verify or falsify certain claims.
  5. A conclusion on why this paper matters now in 2026, and what would have to happen for it to become a well-known paper in 2031.

  Be honest in all responses.
  """

  attr :paper, :map, default: nil
  attr :research_list, :list, required: true
  attr :research_list_expanded?, :boolean, required: true
  attr :streams, :map, required: true
  attr :more?, :boolean, required: true
  attr :shown, :integer, required: true

  def page(assigns) do
    assigns = assign(assigns, :analysis_prompt, @analysis_prompt)

    ~H"""
    <div
      id="paper-daily-top"
      tabindex="-1"
      phx-hook=".PaperNavigation"
      data-paper={@paper && @paper.anchor}
    >
      <section
        :if={@paper}
        id="paper-daily-detail"
        class="rg-blog rg-sheet paper-daily"
        aria-labelledby="paper-reading-title"
      >
        <.link patch="/paper-pro-daily">All research</.link>
        <.paper id={"reading-#{@paper.id}"} paper={@paper} standalone />
      </section>
      <section
        :if={is_nil(@paper) || @shown > 0}
        id="paper-daily-feed"
        hidden={not is_nil(@paper)}
        class="rg-blog rg-sheet paper-daily"
        aria-labelledby="paper-daily-title"
      >
        <header class="rg-blog__intro">
          <h1 id="paper-daily-title">Paper Pro Daily</h1>
          <p>A research paper each day, read with ChatGPT Astra 6 Pro.</p>
          <.view_switch active={:list} />
          <div class="paper-daily__actions">
            <Regent.Primitives.copy_button
              id="paper-daily-copy-page"
              url="/paper-pro-daily.md"
            >
              Copy Page
            </Regent.Primitives.copy_button>
            <Regent.Primitives.button
              id="paper-daily-view-prompt"
              variant="secondary"
              aria-haspopup="dialog"
              aria-controls="paper-daily-prompt-dialog"
              phx-click={JS.dispatch("regents:open", to: "#paper-daily-prompt-dialog")}
            >
              View Prompt
            </Regent.Primitives.button>
          </div>
        </header>

        <nav
          :if={@research_list != []}
          id="paper-daily-research"
          class="paper-daily__research"
          aria-labelledby="paper-daily-research-title"
        >
          <h2 id="paper-daily-research-title">Research List</h2>
          <ol
            id="paper-daily-research-list"
            tabindex={if @research_list_expanded?, do: "0"}
            class={[
              "paper-daily__research-list",
              @research_list_expanded? && "paper-daily__research-list--expanded"
            ]}
          >
            <li
              :for={{paper, index} <- Enum.with_index(@research_list)}
              hidden={!@research_list_expanded? && index >= 5}
            >
              <.link patch={"/paper-pro-daily/#{paper.target}"} data-paper-link>{paper.title}</.link>
            </li>
          </ol>
          <p
            :if={@research_list_expanded?}
            id="paper-daily-research-scroll-cue"
            class="paper-daily__scroll-cue"
            phx-hook="ResearchScrollCue"
            data-scroll-target="paper-daily-research-list"
          >
            <span data-scroll-chevron aria-hidden="true">
              <svg viewBox="0 0 24 24" fill="none">
                <path d="m6 9 6 6 6-6" stroke="currentColor" stroke-width="2" />
              </svg>
            </span>
            <span>Scroll for more papers</span>
          </p>
          <Regent.Primitives.button
            :if={length(@research_list) > 5}
            id="paper-daily-research-toggle"
            variant="secondary"
            aria-controls="paper-daily-research-list"
            aria-expanded={to_string(@research_list_expanded?)}
            phx-click="toggle_research_list"
          >
            {if @research_list_expanded?, do: "Show less", else: "Show more"}
          </Regent.Primitives.button>
        </nav>

        <ol id="paper-daily-list" class="paper-daily__list" phx-update="stream" role="list">
          <li :for={{dom_id, day} <- @streams.days} id={dom_id}>
            <.day id={dom_id} papers={day.papers} />
          </li>
        </ol>

        <p
          :if={@more?}
          id="paper-daily-more"
          class="paper-daily__more"
          role="status"
          phx-hook="InfiniteScroll"
          data-event="load_more"
          data-cursor={@shown}
        >
          Loading more papers…
        </p>
        <p :if={@shown == 0} class="paper-daily__more">No papers yet.</p>
        <div :if={!@more? && @shown > 0} class="paper-daily__end">
          <a
            href="#paper-daily-top"
            class="rg-button rg-button--secondary"
            id="paper-daily-return-top"
          >
            Return to top
          </a>
        </div>
      </section>
    </div>
    <Regent.Structure.dialog
      id="paper-daily-prompt-dialog"
      class="paper-daily__prompt-dialog"
      aria-labelledby="paper-daily-prompt-title"
      phx-hook="InfoDialog"
    >
      <h2 id="paper-daily-prompt-title">Prompt to ChatGPT Pro for Paper Analysis</h2>
      <pre id="paper-daily-analysis-prompt">{@analysis_prompt}</pre>
      <div class="paper-daily__actions">
        <Regent.Primitives.copy_button
          id="paper-daily-copy-prompt"
          target="paper-daily-analysis-prompt"
        >
          Copy prompt
        </Regent.Primitives.copy_button>
        <form method="dialog">
          <Regent.Primitives.button variant="secondary" type="submit">Close</Regent.Primitives.button>
        </form>
      </div>
    </Regent.Structure.dialog>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".PaperNavigation">
      export default {
        mounted() {
          this.reading = this.el.dataset.paper
          this.scroller = this.el.closest("#app-shell-scroller")
          this.remember = () => {
            if (this.el.dataset.paper) return
            this.scroll = {
              shell: this.scroller.scrollTop,
              page: window.scrollY,
              list: document.getElementById("paper-daily-research-list")?.scrollTop || 0
            }
          }
          // Capture before the shell resets the scroller for a new destination,
          // including a browser Forward after the reader has moved in the feed.
          window.addEventListener("phx:before-navigate", this.remember)
        },
        updated() {
          const reading = this.el.dataset.paper
          if (reading === this.reading) return
          const previous = this.reading
          this.reading = reading
          if (reading) {
            document.getElementById("paper-reading-title")?.focus({preventScroll: true})
            this.el.scrollIntoView({block: "start", behavior: "instant"})
          } else if (this.scroll) {
            const link = this.el.querySelector(`[data-paper-link][href="/paper-pro-daily/${previous}"]`)
            link?.focus({preventScroll: true})
            const list = document.getElementById("paper-daily-research-list")
            if (list) list.scrollTop = this.scroll.list
            this.scroller.scrollTop = this.scroll.shell
            window.scrollTo({top: this.scroll.page, behavior: "instant"})
          }
        },
        destroyed() {
          window.removeEventListener("phx:before-navigate", this.remember)
        }
      }
    </script>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".PaperMath">
      // The same local KaTeX the blog uses; a paper added by scrolling gets its maths too.
      const mathModuleURL = "/assets/regent-blog/katex.mjs"

      export default {
        mounted() {
          const equations = [...this.el.querySelectorAll("[data-math-style]")]
          if (!equations.length) return

          import(mathModuleURL)
            .then(({default: katex}) => {
              for (const equation of equations) {
                try {
                  katex.render(equation.textContent, equation, {
                    displayMode: equation.dataset.mathStyle === "display",
                    output: "mathml", trust: false, throwOnError: true, maxExpand: 1000, maxSize: 20,
                  })
                  equation.dataset.mathReady = "true"
                } catch {
                  equation.dataset.mathReady = "error"
                }
              }
            })
            .catch(() => {
              for (const equation of equations) equation.dataset.mathReady = "error"
            })
        }
      }
    </script>
    """
  end

  attr :graph, :map, required: true
  attr :selected, :map, default: nil

  def map(assigns) do
    ~H"""
    <section class="paper-map rg-sheet" aria-labelledby="paper-map-title">
      <header class="paper-map__intro">
        <div>
          <p class="paper-map__collection">Paper Pro Daily</p>
          <h1 id="paper-map-title">Research Map</h1>
          <p>Explore the archive by topic. Each point opens a paper and its analysis.</p>
        </div>
        <.view_switch active={:map} />
      </header>

      <p :if={@graph.nodes == []}>No papers yet.</p>
      <figure :if={@graph.nodes != []} class="paper-map__figure">
        <div
          id="paper-map"
          class="paper-map__board"
          phx-hook="PaperMap"
          phx-mounted={JS.ignore_attributes(["data-map-ready"])}
        >
          <canvas id="paper-map-canvas" data-map-canvas phx-update="ignore" aria-hidden="true"></canvas>

          <p id="paper-map-help" class="paper-map__help">
            Drag to move. Scroll or pinch to zoom.
          </p>

          <div class="paper-map__controls" aria-label="Map controls" role="group">
            <button type="button" data-map-control="out" aria-label="Zoom out">
              <Regent.Icons.icon name="minus" />
            </button>
            <output id="paper-map-zoom" phx-update="ignore" data-map-zoom aria-label="Zoom">100%</output>
            <button type="button" data-map-control="in" aria-label="Zoom in">
              <Regent.Icons.icon name="plus" />
            </button>
            <button type="button" data-map-control="reset" aria-label="Reset view">
              <Regent.Icons.icon name="scan" />
            </button>
          </div>

          <div
            class="paper-map__viewport"
            data-map-viewport
            tabindex="0"
            role="region"
            aria-label="Paper network"
            aria-describedby="paper-map-help"
          >
            <svg
              class="paper-map__svg"
              data-map-svg
              viewBox="-420 -420 840 840"
              xmlns="http://www.w3.org/2000/svg"
            >
              <g
                id="paper-map-world"
                data-map-world
                phx-mounted={JS.ignore_attributes(["transform"])}
              >
                <g class="paper-map__rings" aria-hidden="true">
                  <circle :for={r <- [72, 144, 216, 288, 360]} r={r} />
                  <path d="M-378 0h756M0-378v756" />
                  <circle r="4" class="paper-map__center" />
                </g>
                <g class="paper-map__edges" aria-hidden="true">
                  <line
                    :for={edge <- @graph.edges}
                    x1={edge.x1}
                    y1={edge.y1}
                    x2={edge.x2}
                    y2={edge.y2}
                    data-kind={edge.kind}
                    data-topic={edge.topic}
                  />
                </g>
                <g :for={topic <- @graph.clusters} data-topic={topic.key} aria-hidden="true">
                  <circle class="paper-map__hub" cx={topic.x} cy={topic.y} r="15" />
                  <circle class="paper-map__hub-core" cx={topic.x} cy={topic.y} r="4" />
                  <text class="paper-map__topic-label" x={topic.label_x} y={topic.label_y}>
                    {topic.label}
                  </text>
                </g>
                <a
                  :for={node <- @graph.nodes}
                  id={"map-node-#{node.id}"}
                  class="paper-map__node"
                  href={"/paper-pro-daily/#{node.anchor}"}
                  data-map-paper={node.id}
                  data-topic={node.topic}
                  data-title={node.title}
                  data-byline={node.byline}
                  data-date={Calendar.strftime(node.date, "%b %-d, %Y")}
                  aria-label={node.title}
                  aria-haspopup="dialog"
                >
                  <circle class="paper-map__hit" cx={node.x} cy={node.y} r="13" />
                  <circle class="paper-map__point" cx={node.x} cy={node.y} r="5" />
                </a>
              </g>
            </svg>
          </div>

          <div id="paper-map-tip" class="paper-map__tip" phx-update="ignore" data-map-tip hidden>
            <strong data-map-tip-title></strong>
            <span data-map-tip-meta></span>
          </div>
        </div>

        <figcaption class="paper-map__caption">
          <p><strong>{length(@graph.nodes)} papers</strong> · Lines show topical links.</p>
          <ul class="paper-map__legend" aria-label="Topics">
            <li :for={topic <- @graph.clusters} data-topic={topic.key}>
              <span aria-hidden="true"></span>{topic.label}<small>{topic.count}</small>
            </li>
          </ul>
        </figcaption>
      </figure>

      <Regent.Structure.dialog
        :if={@selected}
        id="paper-map-dialog"
        class="paper-map__dialog"
        aria-labelledby={@selected.anchor}
        phx-hook="InfoDialog"
        data-open
        data-close-event="close_map_paper"
      >
        <form method="dialog" class="paper-map__close">
          <Regent.Primitives.button variant="secondary" type="submit" arrow={false} autofocus>
            Close
          </Regent.Primitives.button>
        </form>
        <.paper id={"map-paper-#{@selected.id}"} paper={@selected} full? />
      </Regent.Structure.dialog>
    </section>
    """
  end

  attr :active, :atom, required: true

  defp view_switch(assigns) do
    ~H"""
    <nav class="paper-daily__views" aria-label="Paper views">
      <.link patch="/paper-pro-daily" aria-current={if @active == :list, do: "page"}>
        <Regent.Icons.icon name="list" /> List
      </.link>
      <.link patch="/paper-pro-daily/map" aria-current={if @active == :map, do: "page"}>
        <Regent.Icons.icon name="network" /> Map
      </.link>
    </nav>
    """
  end

  attr :id, :string, required: true
  attr :papers, :list, required: true

  # A day with several papers opens with a choice of them above the first one;
  # choosing another shows it in the first one's place, at once in the page and
  # moving as the site's tabs do (`PaperPicks`).
  defp day(assigns) do
    ~H"""
    <div
      :if={length(@papers) > 1}
      id={"#{@id}-picks"}
      class={["paper-daily__picks", "paper-daily__picks--#{min(length(@papers), 4)}"]}
      role="group"
      aria-label={
        Enum.find_value(
          @papers,
          "Papers",
          &("Papers for " <> Calendar.strftime(&1.date, "%B %-d, %Y"))
        )
      }
      phx-hook="PaperPicks"
      data-variant={RegentsWeb.Motion.standard("tabs")}
    >
      <button
        :for={{paper, index} <- Enum.with_index(@papers)}
        id={"paper-#{paper.id}-pick"}
        type="button"
        class="paper-daily__pick"
        aria-pressed={to_string(index == 0)}
        aria-controls={"paper-#{paper.id}"}
        phx-click={pick(@id, paper.id)}
      >
        <img
          class="paper-daily__pick-image"
          src={paper.picture}
          alt=""
          loading="lazy"
          decoding="async"
        />
        <span class="paper-daily__pick-title">{short_title(paper.title)}</span>
        <span :if={paper.authors != []} class="paper-daily__pick-authors">
          {Enum.join(paper.authors, ", ")}
        </span>
        <span class="paper-daily__pick-mark" aria-hidden="true"></span>
      </button>
    </div>
    <div
      :for={{paper, index} <- Enum.with_index(@papers)}
      id={"paper-#{paper.id}"}
      class="paper-daily__panel"
      hidden={index > 0}
    >
      <.paper id={"paper-#{paper.id}"} paper={paper} />
    </div>
    """
  end

  defp pick(day_id, paper_id) do
    JS.set_attribute({"hidden", ""}, to: "##{day_id} .paper-daily__panel")
    |> JS.remove_attribute("hidden", to: "#paper-#{paper_id}")
    |> JS.set_attribute({"aria-pressed", "false"}, to: "##{day_id} .paper-daily__pick")
    |> JS.set_attribute({"aria-pressed", "true"}, to: "#paper-#{paper_id}-pick")
  end

  defp short_title(title) do
    if String.length(title) > 40,
      do: String.trim_trailing(String.slice(title, 0, 40)) <> "…",
      else: title
  end

  attr :id, :string, required: true
  attr :paper, :map, required: true
  attr :standalone, :boolean, default: false
  attr :full?, :boolean, default: false

  defp paper(assigns) do
    assigns = assign(assigns, :full?, assigns.full? || assigns.standalone)

    ~H"""
    <article
      class="paper-daily__item"
      aria-labelledby={if(@standalone, do: "paper-reading-title", else: @paper.anchor)}
    >
      <img
        class="paper-daily__image"
        src={@paper.picture}
        alt={@paper.picture_alt}
        loading="lazy"
        decoding="async"
      />
      <div class="paper-daily__copy">
        <time datetime={Date.to_iso8601(@paper.date)}>{Calendar.strftime(@paper.date, "%B %-d, %Y")}</time>
        <h1 :if={@standalone} id="paper-reading-title" tabindex="-1">{@paper.title}</h1>
        <h2 :if={!@standalone} id={@paper.anchor} tabindex="-1">{@paper.title}</h2>
        <p class="paper-daily__links">
          <a href={@paper.arxiv_url} rel="noopener noreferrer">Paper Link</a>
          <a href={@paper.chatgpt_url} rel="noopener noreferrer">ChatGPT Thread</a>
        </p>
        <div class="paper-daily__actions paper-daily__paper-actions">
          <.icon_copy id={"#{@id}-copy-details"} text={@paper.markdown} icon="copy">
            Copy Details
          </.icon_copy>
          <.icon_copy id={"#{@id}-share"} text={@paper.url} icon="share">Share</.icon_copy>
        </div>
        <div
          id={"#{@id}-opening"}
          class="rg-blog__prose paper-daily__text"
          phx-hook=".PaperMath"
          phx-update="ignore"
        >
          {markdown_html(@paper.opening_html)}
        </div>
        <hr class="paper-daily__analysis-rule" />
        <p class="paper-daily__author">Analysis by {@paper.author}</p>
        <div
          :if={!@full?}
          id={"#{@id}-excerpt"}
          class="rg-blog__prose paper-daily__text"
          phx-hook=".PaperMath"
          phx-update="ignore"
        >
          {markdown_html(@paper.excerpt_html)}
        </div>
        <div
          :if={@paper.more? || @full?}
          id={"#{@id}-full"}
          class="rg-blog__prose paper-daily__text"
          tabindex="-1"
          hidden={!@full?}
          phx-hook=".PaperMath"
          phx-update="ignore"
        >
          {markdown_html(@paper.html)}
          <Regent.Primitives.button
            :if={!@full?}
            id={"#{@id}-show-less"}
            variant="secondary"
            class="paper-daily__read-more"
            aria-controls={"#{@id}-full"}
            phx-click={show_less(@id)}
          >
            Show less
          </Regent.Primitives.button>
        </div>
        <button
          :if={@paper.more? && !@full?}
          id={"#{@id}-read-more"}
          type="button"
          class="rg-button rg-button--secondary paper-daily__read-more"
          aria-controls={"#{@id}-full"}
          aria-expanded="false"
          phx-click={read_more(@id)}
        >
          <span class="rg-button__label">Read more</span>
        </button>
      </div>
    </article>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, required: true
  attr :icon, :string, required: true
  slot :inner_block, required: true

  defp icon_copy(assigns) do
    ~H"""
    <Regent.Primitives.copy_button id={@id} text={@text}>
      <span class="paper-daily__copy-label">
        <Regent.Icons.icon name={@icon} />
        {render_slot(@inner_block)}
      </span>
    </Regent.Primitives.copy_button>
    """
  end

  # The whole answer takes the opening's place, and reading carries on from its start.
  defp read_more(id) do
    JS.set_attribute({"hidden", ""}, to: "##{id}-excerpt")
    |> JS.remove_attribute("hidden", to: "##{id}-full")
    |> JS.set_attribute({"hidden", ""}, to: "##{id}-read-more")
    |> JS.set_attribute({"aria-expanded", "true"}, to: "##{id}-read-more")
    |> JS.focus(to: "##{id}-full")
  end

  defp show_less(id) do
    JS.set_attribute({"hidden", ""}, to: "##{id}-full")
    |> JS.remove_attribute("hidden", to: "##{id}-excerpt")
    |> JS.remove_attribute("hidden", to: "##{id}-read-more")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "##{id}-read-more")
    |> JS.focus(to: "##{id}-read-more")
  end

  # The HTML is MDEx-rendered with raw HTML switched off, from papers only a release command writes.
  # sobelow_skip ["XSS.Raw"]
  defp markdown_html(html), do: Phoenix.HTML.raw(html)
end
