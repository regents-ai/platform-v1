/**
 * The board of Techtree's demo (RegentsWeb.Techtree.Journey.Demo): the chosen
 * comparison's final test, case by case. The server always draws the finished board;
 * a replay only plays the test toward it. Attempts run across the board, each case's
 * solved attempts fill in turn, both figures count up and the verdict lights.
 *
 * It plays once when the board first comes into view, when Replay is pressed with a
 * pointer and when a comparison is chosen with one; never for a key or a script, and
 * never with less motion asked for. A patch stops it, so the board shows the truth.
 */
import {createScope, createTimeline, type Scope} from "animejs"
import {EASE_OUT, byPointer, lastInputByPointer, still} from "../../hooks/motion/shared"
import {cometOf, odometer, runRim, sendComet} from "../../journey/motion"

type DemoHook = {el: HTMLElement; scope?: Scope; slug?: string; seen?: IntersectionObserver}

export const TechtreeDemo = {
  mounted(this: DemoHook) {
    const board = this.el
    this.slug = board.dataset.slug
    const scope = createScope({root: board, mediaQueries: {reduced: "(prefers-reduced-motion: reduce)"}})
    let stop = () => {}

    this.scope = scope.add(() => {
      scope.add("replay", () => {
        stop()
        stop = still(board) ? () => {} : replay(board)
      })
      scope.add("stop", () => {
        stop()
        stop = () => {}
      })
      const press = (event: MouseEvent) => {
        if (byPointer(event) && (event.target as Element).closest("[data-replay]")) scope.methods.replay()
      }
      board.addEventListener("click", press)
      return () => {
        board.removeEventListener("click", press)
        stop()
      }
    })

    this.seen = new IntersectionObserver(([entry], watch) => {
      if (!entry?.isIntersecting) return
      watch.disconnect()
      scope.methods.replay()
    }, {threshold: 0.4})
    this.seen.observe(board)
  },

  beforeUpdate(this: DemoHook) {
    this.scope?.methods.stop()
  },

  updated(this: DemoHook) {
    const slug = this.el.dataset.slug
    if (slug === this.slug) return
    this.slug = slug
    if (lastInputByPointer()) this.scope?.methods.replay()
  },

  destroyed(this: DemoHook) {
    this.seen?.disconnect()
    this.scope?.revert()
  },
}

// Plays the final test on the board; returns what puts the board back as drawn.
function replay(board: HTMLElement) {
  const summary = board.querySelector<HTMLElement>(".ttj-summary[data-shown]")!
  const cases = [...board.querySelectorAll<HTMLElement>(".ttj-case")]
  const figures = [...summary.querySelectorAll<HTMLElement>("[data-count]")].map(odometer)
  const verdict = summary.querySelector<HTMLElement>(".ttj-summary__verdict")!
  const each = 1600 / cases.length
  let playing = true

  const timeline = createTimeline({autoplay: true, onComplete: () => stop()})
  for (const at of [0, 800, 1600]) sendComet(timeline, cometOf(board, "attempts"), at, 640, 140)
  cases.forEach((test, i) => {
    const solved = [...test.querySelectorAll<HTMLElement>(".ttj-case__pip--on")]
    if (solved.length) timeline.add(solved, {opacity: [0, 1], scale: [0.3, 1], duration: 220, ease: EASE_OUT}, 160 + i * each)
  })
  for (const figure of figures) figure.count(timeline, 160, 1700)
  timeline.add(verdict, {opacity: [0.35, 1], duration: 300}, 1900)
  runRim(timeline, verdict, 1900, 560)
  timeline.add(verdict.querySelector(".journey-lit")!, {opacity: [0, 1], duration: 300}, 1960)

  function stop() {
    if (!playing) return
    playing = false
    timeline.revert()
    for (const figure of figures) figure.restore()
    for (const run of board.querySelectorAll(".journey-run")) run.remove()
  }
  return stop
}
