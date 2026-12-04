/**
 * The light every journey shares, for a product's story to place on its timeline: the
 * comet that runs a wire and the trace it leaves, the light running once round what it
 * reaches, a stream's flow, a figure that counts up, and the gate that plays a loop
 * only while its picture is on screen and motion is allowed. journey.css draws the parts.
 */
import {animate, type EasingParam, type Timeline} from "animejs"
import {EASE_IN_OUT, EASE_OUT} from "../hooks/motion/shared"

// The light's parts on one wire under `root`, those drawn at this size: the trace it
// leaves and the comet's wake, tail and head, each a copy of the wire's path marked
// `data-comet` with the wire's name.
export const cometOf = (root: ParentNode, id: string) =>
  [...root.querySelectorAll<SVGPathElement>(`[data-comet="${id}"]`)].filter(part => part.getClientRects().length > 0)

// How far each part of the comet runs ahead of the wake, in hundredths of its wire, and
// the comet's whole length, so it starts off the wire.
const lead = (part: Element) =>
  part.classList.contains("journey-comet--head") ? 24 : part.classList.contains("journey-comet--tail") ? 12 : 0
const COMET = 28

/**
 * Sends the light along a wire, starting at `at`: the comet's parts run the whole
 * path together, the head leading, and the trace fills the wire behind the head, then
 * fades over `fade` once the comet has passed. Returns when the head reaches the end.
 */
export function sendComet(tl: Timeline, parts: SVGPathElement[], at: number, duration: number, fade = 600) {
  for (const part of parts) {
    if (part.classList.contains("journey-trace")) {
      tl.add(part, {
        strokeDashoffset: {from: 203, to: 75, duration, ease: "linear"},
        opacity: [
          {from: 0, to: 0.55, duration: duration * 0.2, ease: "linear"},
          {to: 0.55, duration: duration * 0.8},
          {to: 0, duration: fade, ease: EASE_OUT},
        ],
      }, at)
    } else {
      const ahead = lead(part)
      tl.add(part, {strokeDashoffset: [COMET - ahead, -100 - ahead], opacity: [0, 1, 1, 1, 0], duration, ease: "linear"}, at)
    }
  }
  return arrival(at, duration)
}

// When a comet sent at `at` for `duration` reaches its wire's end with its head.
export const arrival = (at: number, duration: number) => at + (duration * 100) / (COMET + 100)

const SVG = "http://www.w3.org/2000/svg"

/**
 * Runs the light once round `target`'s border at `at`: a short hot dash round an
 * outline laid over it, its rounded box or, when `round`, a circle. The outline stays
 * hidden until the run and goes when the story is taken down.
 */
export function runRim(tl: Timeline, target: Element, at: number, duration: number, round = false) {
  const svg = document.createElementNS(SVG, "svg")
  svg.setAttribute("class", "journey-run")
  svg.setAttribute("aria-hidden", "true")
  const shape = document.createElementNS(SVG, round ? "circle" : "rect")
  shape.setAttribute("pathLength", "100")
  svg.append(shape)
  target.append(svg)
  tl.add(shape, {strokeDashoffset: [12, -100], opacity: [0, 1, 1, 0], duration, ease: EASE_IN_OUT}, at)
}

// The length of one loop of a stream.
export const FLOW = 20_000

/**
 * A stream's flow: its strip of pulses moves along under the stream's grid of lights,
 * a whole number of pulses each loop, so the loop has no seam. Streams beside each
 * other take their own `pulses` and `phase` (0 to 10), so they never move as one.
 */
export const stream = (strip: Element, pulses = 4, phase = 0) =>
  animate(strip, {x: [`-${10 * pulses + phase}%`, `-${phase}%`], duration: FLOW, ease: "linear", loop: true})

// A loop that is built each time it plays and reverted when it rests, newest first
// since its animations may share an element, so nothing it moved is left part-way.
export type Ambient = {play(): void; rest(): void}
export type Revertible = {revert(): unknown}

export const ambient = (build: () => Revertible[]): Ambient => {
  let running: Revertible[] = []
  return {
    play() {
      if (!running.length) running = build()
    },
    rest() {
      for (const animation of running.reverse()) animation.revert()
      running = []
    },
  }
}

/**
 * Plays a loop only while `el` is on screen and nothing holds it, and rests it
 * otherwise, so nothing it moved is left part-way. A story holds its loops once the
 * scroll has moved the picture, from the timeline's onUpdate, and stops the gate when
 * it is taken down. The engine itself pauses every animation while the tab is hidden.
 */
export function onScreen(el: Element, loop: Ambient) {
  let seen = false
  let held = false
  const sync = () => (seen && !held ? loop.play() : loop.rest())
  const watch = new IntersectionObserver(([entry]) => {
    seen = entry?.isIntersecting ?? false
    sync()
  })
  watch.observe(el)
  return {
    hold(on: boolean) {
      if (on === held) return
      held = on
      sync()
    },
    stop() {
      watch.disconnect()
      loop.rest()
    },
  }
}

// A digit's row in a counting figure, in em; journey.css gives each row this height.
const ROW = 1.2

/**
 * A figure made ready to count up: each digit becomes a column in a slot one digit
 * high, which moves by transform alone. The column holds the digit itself and then 0
 * to that digit, so at rest the figure reads as the page drew it. The slot keeps its
 * digit, unseen, so it stands on the figure's baseline at the digit's width and a screen
 * reader reads the figure once; the column is hidden from one.
 * `count` adds the count to the story: from `at`, every digit turns from 0 up to its
 * own. `restore` puts the figure back.
 */
export function odometer(el: HTMLElement) {
  const original = el.innerHTML
  const columns: {column: HTMLElement; digit: number}[] = []
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
  const texts: Text[] = []
  while (walker.nextNode()) texts.push(walker.currentNode as Text)

  for (const text of texts) {
    const parts = document.createDocumentFragment()
    for (const char of text.data) {
      if (!/\d/.test(char)) {
        parts.append(char)
        continue
      }
      const digit = Number(char)
      const slot = Object.assign(document.createElement("span"), {className: "journey-odo"})
      const hold = Object.assign(document.createElement("span"), {className: "journey-odo__hold", textContent: char})
      const column = Object.assign(document.createElement("span"), {className: "journey-odo__roll"})
      column.setAttribute("aria-hidden", "true")
      for (const row of [digit, ...Array.from({length: digit + 1}, (_, i) => i)]) {
        column.append(Object.assign(document.createElement("span"), {textContent: String(row)}))
      }
      slot.append(hold, column)
      parts.append(slot)
      columns.push({column, digit})
    }
    text.replaceWith(parts)
  }

  return {
    count(tl: Timeline, at: number, duration: number, ease: EasingParam = EASE_OUT) {
      for (const {column, digit} of columns) {
        tl.add(column, {y: ["0em", `${-ROW}em`], duration: 1}, at)
        tl.add(column, {y: [`${-ROW}em`, `${-ROW * (digit + 1)}em`], duration, ease}, at + 1)
      }
    },
    restore: () => {
      el.innerHTML = original
    },
  }
}
