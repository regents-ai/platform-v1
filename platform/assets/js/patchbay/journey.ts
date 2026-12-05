/**
 * Patchbay's landing journey (#signals) and the demo that closes it (#terminal).
 *
 * The journey plugs an agent into Patchbay's three feeds, cable by cable, on the one
 * scroll-scrubbed timeline the kit builds (assets/js/journey/story.ts):
 *   1. Agent: a call goes out to a site and comes back failed; the agent's rim lights red.
 *   2-4. x402, CVEs, WebMCP: the feed's loose cable lets go, its cable draws itself into its
 *        socket, the socket lights, the feed comes in, and comets carry its records to the
 *        agent; the readout shows the first record and the feed's count as the first lands.
 *   5. Fix: a comet runs every cable, the call goes out again and comes back good; the
 *      agent's rim lights green and the readout shows the verified known fixes.
 *   6. Offers: the picture holds; the readout turns to an example offer and its paid
 *      chip lights. Nothing else moves.
 * The page draws chapter 1 as it stands at the top; every first tween starts from it.
 *
 * The demo's chosen feed lives in its LiveComponent. The page draws it finished; the hook
 * plays a comet down the chosen cable with the records arriving as it passes each one,
 * when a feed is chosen by pointer and once when the demo first comes into view.
 */
import {createScope, createTimeline, type Scope, type Timeline} from "animejs"
import {LENGTH, journeyHook, type Chapter, type Scene} from "../journey/story"
import {cometOf, odometer, runRim, sendComet} from "../journey/motion"
import {EASE_OUT, lastInputByPointer, still} from "../hooks/motion/shared"
import {onFirstSight} from "../hooks/motion/reveals"

const FEEDS = ["x402", "cves", "webmcp"] as const

const all = <E extends Element = HTMLElement>(root: ParentNode, selector: string) => [...root.querySelectorAll<E>(selector)]

function story({stage, timeline: tl, chapter}: Scene) {
  // The copy of a part drawn at this size: the wires are drawn once for each size.
  const one = (selector: string) => all(stage, selector).find(el => el.getClientRects().length > 0)!
  const of = (selector: string, feed: string) => one(`${selector}[data-mode="${feed}"]`)
  const agent = one(".pbj-agent")
  const failed = one(".pbj-agent__failed")
  const fixed = one(".pbj-agent__fixed")
  const site = one(".pbj-site")
  const readout = one(".pbj-readout")
  const screens = all(stage, ".pbj-screen")
  const chip = (n: number) => screens[n - 1].querySelector<HTMLElement>(".pbj-chip")!
  const figures: ReturnType<typeof odometer>[] = []

  // The readout turns to screen `n` as the record it shows lands, its figure, if it has
  // one, counting up.
  const show = (n: number, at: number, {length}: Chapter) => {
    tl.add(screens[n - 2], {opacity: [1, 0], duration: length * 0.05}, at)
    tl.add(screens[n - 1], {opacity: [0, 1], duration: length * 0.06}, at)
    runRim(tl, readout, at, length * 0.14)
    const count = screens[n - 1].querySelector<HTMLElement>("[data-count]")
    if (!count) return
    const figure = odometer(count)
    figure.count(tl, at, length * 0.22)
    figures.push(figure)
  }

  // 1. Agent. The drawn failure goes out, the call runs to the site, and its answer
  // comes back failed.
  const c1 = chapter(1)
  tl.add(failed, {opacity: [1, 0], duration: c1.length * 0.06}, c1.start + c1.length * 0.04)
  const reached = sendComet(tl, cometOf(stage, "call"), c1.start + c1.length * 0.12, c1.length * 0.26, c1.length * 0.08)
  runRim(tl, site, reached, c1.length * 0.14)
  const refused = sendComet(tl, cometOf(stage, "failed"), reached + c1.length * 0.04, c1.length * 0.26, c1.length * 0.08)
  tl.add(failed, {opacity: [0, 1], duration: c1.length * 0.06}, refused)
  runRim(tl, agent, refused, c1.length * 0.16)

  // 2-4. Each feed plugs in, in its own chapter.
  FEEDS.forEach((feed, i) => {
    const c = chapter(i + 2)
    const {start, length} = c
    if (i === 0) tl.add(failed, {opacity: [1, 0], duration: length * 0.08}, start)
    tl.add(of(".pbj-loose", feed), {opacity: [1, 0], duration: length * 0.12}, start + length * 0.04)
    const cable = of(".pbj-cable", feed).querySelector("[data-wire]")!
    tl.add(cable, {strokeDashoffset: [-100, 0], duration: length * 0.22, ease: EASE_OUT}, start + length * 0.08)
    const plugged = start + length * 0.3
    const socket = of(".pbj-socket", feed)
    runRim(tl, socket.querySelector(".pbj-socket__port")!, plugged, length * 0.14, true)
    tl.add(socket.querySelector(".pbj-glow")!, {opacity: [0, 1], duration: length * 0.08}, plugged)
    const intake = of(".pbj-feed", feed)
    tl.add(intake, {opacity: [0, 1], duration: length * 0.1}, plugged)
    tl.add(intake.querySelector(".journey-flow")!, {x: ["0%", "-30%"], duration: LENGTH - 1 - plugged}, plugged)
    const comet = cometOf(stage, feed)
    const lands = sendComet(tl, comet, plugged + length * 0.04, length * 0.2, length * 0.08)
    sendComet(tl, comet, plugged + length * 0.28, length * 0.2, length * 0.08)
    show(i + 2, lands, c)
  })

  // 5. Fix. Every cable carries the light, the call goes out again, and its answer
  // comes back good.
  const c5 = chapter(5)
  for (const feed of FEEDS) sendComet(tl, cometOf(stage, feed), c5.start + c5.length * 0.02, c5.length * 0.14, c5.length * 0.05)
  const again = sendComet(tl, cometOf(stage, "call"), c5.start + c5.length * 0.08, c5.length * 0.16, c5.length * 0.05)
  runRim(tl, site, again, c5.length * 0.12)
  const answered = sendComet(tl, cometOf(stage, "fixed"), again + c5.length * 0.02, c5.length * 0.16, c5.length * 0.05)
  tl.add(fixed, {opacity: [0, 1], duration: c5.length * 0.06}, answered)
  runRim(tl, agent, answered, c5.length * 0.14)
  show(5, answered, c5)
  runRim(tl, chip(5), answered + c5.length * 0.06, c5.length * 0.12)

  // 6. Offers. The readout turns to the example offer, then its paid chip lights.
  const c6 = chapter(6)
  const offered = c6.start + c6.length * 0.08
  show(6, offered, c6)
  runRim(tl, chip(6), offered + c6.length * 0.14, c6.length * 0.12)

  return () => {
    for (const figure of figures) figure.restore()
  }
}

export const PatchbayJourney = journeyHook(story)

type DemoHook = {el: HTMLElement; scope?: Scope; mode?: string}

export const PatchbayDemo = {
  mounted(this: DemoHook) {
    const root = this.el
    const scope = createScope({root})
    this.mode = root.dataset.mode
    let flight: Timeline | undefined

    this.scope = scope.add(() => {
      // Any flight still running ends; then, when `play`, a comet runs down the chosen
      // feed's rail and each record arrives as its head passes the record's node. Done,
      // it hands everything back to the page.
      scope.add("arrive", (play: boolean) => {
        flight?.revert()
        flight = undefined
        if (!play || still(root)) return
        const mode = root.dataset.mode ?? FEEDS[0]
        const rail = root.querySelector<SVGPathElement>(`[data-wire="rail-${mode}"]`)!
        const rows = all(root, ".pbj-demo__row")
        const nodes = all<SVGCircleElement>(root, ".pbj-demo__node")
        const length = rail.getTotalLength()
        const end = rail.getPointAtLength(length).y
        const run = 640
        // When the head reaches a node, as a share of the run: the rail is straight from
        // its first node to its end, and the head runs 128 hundredths of the rail.
        const passes = (y: number) => (run * ((1 - (end - y) / length) * 100 + 4)) / 128

        flight = createTimeline({onComplete: self => self.revert()})
        sendComet(flight, cometOf(root, `rail-${mode}`), 0, run, 240)
        rows.forEach((row, i) => {
          const at = passes(Number(nodes[i]?.getAttribute("cy") ?? end))
          flight!.add(row, {opacity: {from: 0}, x: {from: -8}, duration: 260, ease: EASE_OUT}, at)
          if (nodes[i]) flight!.add(nodes[i], {opacity: [0.4, 1, 0.4], duration: 360}, at)
        })
      })

      // Arrow keys, Home and End move along the tabs and choose, as tabs do; a choice
      // made from the keyboard is simply there.
      const tabs = all(root, "[role='tab']")
      const keys = (event: KeyboardEvent) => {
        const here = tabs.indexOf(event.target as HTMLElement)
        if (here < 0) return
        const to = {ArrowRight: here + 1, ArrowLeft: here - 1 + tabs.length, Home: 0, End: tabs.length - 1}[event.key]
        if (to === undefined) return
        event.preventDefault()
        const next = tabs[to % tabs.length]
        next.focus()
        next.click()
      }
      root.addEventListener("keydown", keys)
      const sight = onFirstSight(root.querySelector<HTMLElement>(".pbj-demo__screen")!, () => scope.methods.arrive(true))
      return () => {
        root.removeEventListener("keydown", keys)
        sight()
        flight?.revert()
      }
    })
  },

  updated(this: DemoHook) {
    const mode = this.el.dataset.mode
    if (mode === this.mode) return
    this.mode = mode
    this.scope?.methods.arrive(lastInputByPointer())
  },

  destroyed(this: DemoHook) {
    this.scope?.revert()
  },
}
