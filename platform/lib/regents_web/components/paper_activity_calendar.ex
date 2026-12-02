defmodule RegentsWeb.Components.PaperActivityCalendar do
  @moduledoc "A calendar of published papers with one disclosure per day."

  use Phoenix.Component

  attr :id, :string, required: true
  attr :papers, :list, required: true
  attr :mode, :atom, required: true, values: [:list, :map]

  def render(assigns) do
    today = Date.utc_today()
    papers = Enum.group_by(assigns.papers, & &1.date)
    dates = Map.keys(papers)
    first = Enum.min(dates, Date, fn -> today end)

    assigns =
      assign(assigns,
        first: first,
        focus_day: Enum.max(dates, Date, fn -> today end),
        papers_by_day: papers,
        weeks: Enum.chunk_every(Date.range(Date.beginning_of_week(first, :sunday), today), 7)
      )

    ~H"""
    <section
      id={@id}
      class="paper-activity"
      data-paper-activity-calendar
      phx-hook=".PaperActivity"
      aria-labelledby={"#{@id}-title"}
    >
      <div class="paper-activity__heading">
        <h2 id={"#{@id}-title"}>Publication activity</h2>
        <div
          class="paper-activity__legend"
          role="img"
          aria-label="Shade scale from 0 to 5 or more papers"
        >
          <span>0</span>
          <i :for={level <- 0..5} class="paper-activity__tile" data-level={level}></i>
          <span>5+</span>
        </div>
      </div>

      <div class="paper-activity__grid">
        <div class="paper-activity__weekdays" aria-hidden="true">
          <span class="paper-activity__weekday--mon">Mon</span>
          <span class="paper-activity__weekday--wed">Wed</span>
          <span class="paper-activity__weekday--fri">Fri</span>
        </div>
        <div class="paper-activity__scroll" data-activity-scroll>
          <div class="paper-activity__weeks">
            <div :for={week <- @weeks} class="paper-activity__week">
              <span class="paper-activity__month" aria-hidden="true">{month(week, @first)}</span>
              <.day
                :for={date <- week}
                calendar={@id}
                date={date}
                papers={Map.get(@papers_by_day, date, [])}
                visible?={Date.compare(date, @first) != :lt}
                focus?={date == @focus_day}
                mode={@mode}
              />
            </div>
          </div>
        </div>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".PaperActivity">
        export default {
          mounted() {
            const root = this.el
            const scroll = root.querySelector("[data-activity-scroll]")
            scroll.scrollLeft = scroll.scrollWidth
            const listeners = new AbortController()
            const options = {signal: listeners.signal}
            let active
            let pinned = false
            let restoreFocus = false
            let closeTimer
            let tabStop

            const cells = () => [...root.querySelectorAll("[data-activity-cell]")]
            const cell = (target) => target instanceof Element ? target.closest("[data-activity-cell]") : null
            const cancelClose = () => window.clearTimeout(closeTimer)

            const keepTabStop = (trigger) => {
              const previous = root.querySelector("[data-activity-cell][tabindex='0']")
              if (previous) previous.tabIndex = -1
              trigger.tabIndex = 0
              tabStop = trigger.dataset.activityDay
            }

            const close = () => {
              cancelClose()
              if (active?.popover.matches(":popover-open")) active.popover.hidePopover()
              active = undefined
              pinned = false
            }

            const reposition = () => {
              if (!active) return
              const {trigger, popover} = active
              const anchor = trigger.getBoundingClientRect()
              const clip = scroll.getBoundingClientRect()
              const center = anchor.left + anchor.width / 2
              const width = document.documentElement.clientWidth
              const height = document.documentElement.clientHeight

              if (center < clip.left || center > clip.right || anchor.bottom <= 0 || anchor.top >= height) {
                close()
                return
              }

              const margin = 12
              const gap = 2
              const {width: panelWidth, height: panelHeight} = popover.getBoundingClientRect()
              const left = Math.max(margin, Math.min(center - panelWidth / 2, width - panelWidth - margin))
              const below = anchor.bottom + gap
              const above = anchor.top - panelHeight - gap
              const top = below + panelHeight <= height - margin ? below : above

              popover.style.left = left + "px"
              popover.style.top = Math.max(margin, top) + "px"
            }

            const open = (trigger) => {
              cancelClose()
              if (active?.trigger === trigger) return

              const popover = root.querySelector("#" + CSS.escape(trigger.getAttribute("popovertarget")))
              if (!popover || typeof popover.showPopover !== "function") return

              close()
              popover.showPopover()
              active = {trigger, popover}
              reposition()
            }

            const within = (target) =>
              target instanceof Node && (active?.trigger.contains(target) || active?.popover.contains(target))

            root.addEventListener("pointerover", (event) => {
              if (event.pointerType !== "mouse") return
              const trigger = cell(event.target)
              if (trigger && !pinned && !active?.popover.contains(document.activeElement)) open(trigger)
              if (within(event.target)) cancelClose()
            }, options)

            root.addEventListener("pointerout", (event) => {
              if (event.pointerType !== "mouse" || pinned || !within(event.target) || within(event.relatedTarget)) return
              cancelClose()
              closeTimer = window.setTimeout(() => {
                if (!within(document.activeElement)) close()
              }, 170)
            }, options)

            root.addEventListener("focusin", (event) => {
              const trigger = cell(event.target)
              if (!trigger) return
              keepTabStop(trigger)
              if (!restoreFocus && trigger.matches(":focus-visible")) open(trigger)
            }, options)

            root.addEventListener("focusout", (event) => {
              if (!within(event.target) || within(event.relatedTarget)) return
              queueMicrotask(() => {
                if (!within(document.activeElement)) close()
              })
            }, options)

            root.addEventListener("click", (event) => {
              const trigger = cell(event.target)
              if (trigger) {
                event.preventDefault()
                if (pinned && active?.trigger === trigger && event.detail !== 0) {
                  close()
                  return
                }

                open(trigger)
                pinned = Boolean(active)
                if (event.detail === 0) active?.popover.querySelector("a")?.focus()
              } else if (event.target.closest("[data-activity-paper]")) {
                close()
              }
            }, options)

            root.addEventListener("keydown", (event) => {
              if (event.key === "Escape" && active) {
                event.preventDefault()
                event.stopPropagation()
                const {trigger} = active
                restoreFocus = true
                close()
                trigger.focus({preventScroll: true})
                restoreFocus = false
                return
              }

              const trigger = cell(event.target)
              if (!trigger) return
              const dates = cells()
              const index = dates.indexOf(trigger)
              const moves = {
                ArrowLeft: index - 7, ArrowRight: index + 7,
                ArrowUp: index - 1, ArrowDown: index + 1,
                Home: 0, End: dates.length - 1
              }
              if (!Object.hasOwn(moves, event.key)) return
              event.preventDefault()
              const next = dates[moves[event.key]]
              if (next) next.focus()
            }, options)

            root.addEventListener("beforetoggle", (event) => {
              if (event.newState === "closed" && event.target === active?.popover) {
                active = undefined
                pinned = false
                cancelClose()
              }
            }, {...options, capture: true})

            window.addEventListener("resize", reposition, options)
            document.addEventListener("scroll", reposition, {...options, capture: true})
            this.updateCalendar = () => {
              const trigger = cells().find((button) => button.dataset.activityDay === tabStop)
              if (trigger) keepTabStop(trigger)
              if (active?.trigger.isConnected && active.popover.isConnected) reposition()
              else close()
            }
            this.destroyCalendar = () => {
              listeners.abort()
              close()
            }
          },

          updated() { this.updateCalendar() },
          destroyed() { this.destroyCalendar() }
        }
      </script>
    </section>
    """
  end

  attr :calendar, :string, required: true
  attr :date, Date, required: true
  attr :papers, :list, required: true
  attr :visible?, :boolean, required: true
  attr :focus?, :boolean, required: true
  attr :mode, :atom, required: true

  defp day(assigns) do
    date = Date.to_iso8601(assigns.date)
    count = length(assigns.papers)

    assigns =
      assign(assigns,
        day: date,
        label: Calendar.strftime(assigns.date, "%A, %B %-d, %Y"),
        count: paper_count(count),
        level: min(count, 5),
        detail_id: "#{assigns.calendar}-papers-#{date}"
      )

    ~H"""
    <div class="paper-activity__day">
      <button
        :if={@visible?}
        id={"#{@calendar}-day-#{@day}"}
        type="button"
        class="paper-activity__cell"
        data-activity-cell
        data-activity-day={@day}
        popovertarget={@detail_id}
        tabindex={if @focus?, do: 0, else: -1}
        aria-label={"#{@label} · #{@count}"}
      >
        <span class="paper-activity__tile" data-level={@level}></span>
      </button>

      <div
        :if={@visible?}
        id={@detail_id}
        class="paper-activity__popover"
        popover="auto"
        aria-labelledby={"#{@detail_id}-title"}
      >
        <div class="paper-activity__popover-heading">
          <p id={"#{@detail_id}-title"}><time datetime={@day}>{@label}</time></p>
          <span>{@count}</span>
        </div>
        <ul :if={@papers != []} class="paper-activity__papers">
          <li :for={paper <- @papers}>
            <.link
              :if={@mode == :list}
              patch={"/paper-pro-daily/#{paper.anchor}"}
              data-paper-link
              data-activity-paper
              data-activity-day={@day}
            >
              {paper.title}
            </.link>
            <a
              :if={@mode == :map}
              href={"/paper-pro-daily/#{paper.anchor}"}
              data-map-locate={paper.id}
              data-activity-paper
              data-activity-day={@day}
            >
              {paper.title}
            </a>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  defp month(week, first) do
    case Enum.find(week, &(&1 == first or (&1.day == 1 and Date.compare(&1, first) == :gt))) do
      nil -> nil
      date -> Calendar.strftime(date, "%b")
    end
  end

  defp paper_count(0), do: "No papers"
  defp paper_count(1), do: "1 paper"
  defp paper_count(count), do: "#{count} papers"
end
