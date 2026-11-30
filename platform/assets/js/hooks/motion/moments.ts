/**
 * Motion for things the server decides: a list that changes, such as a stack
 * of notes, a figure that moves, a refusal, and a tick/stamp for work just done.
 * The page renders every result first; these islands only animate from the old
 * picture to the new one.
 */
import {
  animate,
  createDrawable,
  createLayout,
  createScope,
  spring,
  splitText,
  stagger,
  type AnimationParams,
  type LayoutAnimationParams,
  type Scope,
  type TextSplitter,
} from "animejs"
import {BASE, CLIPPED_CHAR, EASE_OUT, FAST, SLOW, play, still, watched} from "./shared"
import {deny} from "./press"
import {composeHooks, type Hook} from "../../hook_composition"

// How a list moves when the server adds, reorders or drops its items: `bounce`
// for lists and `pop` for notes that come and go. A new item only fades in
// where it lands: a slide or a scale in its entrance stays written on it as
// `translate: none` once it settles. Each is built fresh per change because a
// stagger remembers the items it measured.
export const LAYOUTS: Record<string, () => LayoutAnimationParams> = {
  bounce: () => ({
    ease: spring({bounce: 0.12, duration: 280}),
    enterFrom: {opacity: 0},
    leaveTo: {opacity: 0, transform: "scale(.96)", ease: "cubicBezier(0.23, 1, 0.32, 1)", duration: FAST},
  }),
  pop: () => ({
    ease: spring({bounce: 0.15, duration: 260}),
    enterFrom: {opacity: 0},
    leaveTo: {opacity: 0, transform: "scale(.96)", ease: "cubicBezier(0.23, 1, 0.32, 1)", duration: FAST},
  }),
}

type Drawn = {order: string; ids: [HTMLElement, string][]}

type ListHook = {el: HTMLElement; scope?: Scope; mine?: Set<string>; drawn?: Drawn}

const own = (list: HTMLElement) => new Set([...list.querySelectorAll<HTMLElement>("[data-own]")].map(item => item.id))

const order = (list: HTMLElement) => [...list.querySelectorAll(list.dataset.children!)].map(item => item.id).join(" ")

const drawn = (list: HTMLElement): Drawn => ({
  order: order(list),
  ids: [...list.querySelectorAll<HTMLElement>("[data-layout-id]")].map(el => [el, el.dataset.layoutId!]),
})

/**
 * A list the server owns, built from a table of versions. It renders
 * `data-layout-id` on the list and on every item, names the items in
 * `data-children` and the version in `data-variant`. Supports `data-own`
 * (reader's own item arrives immediately) and `data-redrawn` (skip move when
 * order is unchanged) and lands mid-flight animations on window resize.
 */
export const listHook = (layouts: Record<string, () => LayoutAnimationParams>): Hook => ({
  mounted(this: ListHook) {
    const scope = createScope({root: this.el})

    this.scope = scope.add(() => {
      const layout = createLayout(this.el, {children: this.el.dataset.children})
      scope.add("record", () => layout.record())
      scope.add("move", () => layout.animate(layouts[this.el.dataset.variant ?? ""]()))

      const land = () => {
        if (layout.timeline?.completed === false) layout.timeline.complete()
      }
      window.addEventListener("resize", land)
      return () => window.removeEventListener("resize", land)
    })
  },

  beforeUpdate(this: ListHook) {
    this.scope?.methods.record()
    this.mine = own(this.el)
    this.drawn = this.el.dataset.redrawn === undefined ? undefined : drawn(this.el)
  },

  updated(this: ListHook) {
    const {mine, drawn} = this
    if (drawn) for (const [el, id] of drawn.ids) el.dataset.layoutId ??= id
    if (still(this.el) || [...own(this.el)].some(id => !mine?.has(id)) || drawn?.order === order(this.el)) return
    this.scope?.methods.move()
  },

  destroyed(this: ListHook) {
    this.scope?.revert()
  },
})

export const MotionList = listHook(LAYOUTS)

// How the digits that changed arrive. `clip` masks each digit in its own
// slot, so a digit rolling in is hidden until it reaches the slot.
export type Roll = {clip: boolean; move: (up: boolean) => AnimationParams}

export const ROLLS: Record<string, Roll> = {
  roll: {clip: true, move: up => ({y: [up ? "100%" : "-100%", "0%"], duration: SLOW, ease: EASE_OUT})},
  // A balance that changed while the reader watches: the new digits flash in.
  flash: {clip: false, move: () => ({opacity: [0, 1, 0.35, 1], scale: [1.15, 1], duration: SLOW * 2, ease: EASE_OUT})},
}

// What a figure is worth, decimals included, so 1.75 to 2 rolls up.
const worth = (text: string) => Number(text.replace(/[^\d.]/g, ""))

// A figure's characters as the split makes them, which leaves out spaces, so
// a figure with a unit such as "12.5 USDC" lines up digit for digit.
const glyphs = (figure: HTMLElement) => (figure.textContent ?? "").replace(/\s/g, "")

// The figures inside a part of the page, each marked `data-count`.
const figures = (root: HTMLElement) => [...root.querySelectorAll<HTMLElement>("[data-count]")]

type CountHook = {el: HTMLElement; scope?: Scope; before?: string[]; splits: Set<TextSplitter>}

// Put the plain figure back, but only for a split that is still on the page:
// an older one would write its stale figure over the new one.
function join(hook: CountHook, split: TextSplitter) {
  if (!hook.splits.delete(split)) return
  split.revert()
}

/**
 * Figures the server changes, built from a table of versions. A figure may
 * carry a unit, such as "12.5 USDC". Only the characters that changed move,
 * the ones nearest the end first, like a counter turning over. The figure is
 * split into pieces for the move and joined back as soon as it ends, so the
 * page always patches the plain figure it rendered.
 */
export const countHook = (rolls: Record<string, Roll>): Hook => ({
  mounted(this: CountHook) {
    const scope = createScope({root: this.el})
    this.splits = new Set()

    this.scope = scope.add(() => {
      scope.add("roll", (split: TextSplitter, digits: HTMLElement[], up: boolean) => {
        animate(digits, {
          ...rolls[this.el.dataset.variant ?? ""].move(up),
          delay: stagger(45, {from: "last"}),
          onComplete: () => join(this, split),
        })
      })
    })
  },

  beforeUpdate(this: CountHook) {
    for (const split of this.splits) join(this, split)
    this.before = figures(this.el).map(glyphs)
  },

  updated(this: CountHook) {
    const before = this.before ?? []
    const after = figures(this.el)
    if (still(this.el) || after.length !== before.length) return

    const {clip} = rolls[this.el.dataset.variant ?? ""]
    after.forEach((figure, index) => {
      const was = before[index]
      const now = glyphs(figure)
      if (was === now) return

      const split = splitText(figure, {words: false, chars: clip ? CLIPPED_CHAR : true})
      const digits = split.chars.filter((_char, i) => was.at(i - now.length) !== now[i])
      this.splits.add(split)
      this.scope?.methods.roll(split, digits, worth(now) > worth(was))
    })
  },

  destroyed(this: CountHook) {
    for (const split of this.splits) join(this, split)
    this.scope?.revert()
  },
})

export const MotionCount = countHook(ROLLS)

type RefusalHook = {el: HTMLElement; scope?: Scope; said?: string}

/**
 * A message a live page shows when it refuses something. It shakes once when
 * it appears and again whenever it says something new, while `data-refused`
 * is on it. A shake still playing when the message goes stops with it. Pages
 * the server draws once shake their alerts from `motion.ts`.
 */
export const MotionRefusal: Hook = {
  mounted(this: RefusalHook) {
    const scope = createScope({root: this.el})
    this.said = this.el.textContent ?? ""

    this.scope = scope.add(() => {
      scope.add("shake", () => {
        if (this.el.dataset.refused !== undefined) deny(this.el)
      })
      scope.methods.shake()
    })
  },

  updated(this: RefusalHook) {
    const said = this.el.textContent ?? ""
    if (said !== this.said) this.scope?.methods.shake()
    this.said = said
  },

  destroyed(this: RefusalHook) {
    this.scope?.revert()
  },
}

/**
 * A wallet note that goes (`OnchainSteps.notes/1`) fades out where it stood. A
 * copy of its words, with no ids and out of reach of presses and readers, plays
 * in the layer the server keeps beside the notes, so the page never waits for it.
 */
export function leave(note: HTMLElement, notes: HTMLElement | null | undefined) {
  const layer = notes?.querySelector<HTMLElement>(":scope > .onchain-notes__leaving")
  if (!layer?.isConnected || still(layer)) return

  const copy = document.createElement(note.tagName)
  copy.className = note.className
  copy.append(...Array.from(note.childNodes, node => node.cloneNode(true)))
  for (const named of copy.querySelectorAll("[id]")) named.removeAttribute("id")
  copy.dataset.leaving = ""
  copy.inert = true
  copy.setAttribute("aria-hidden", "true")
  layer.append(copy)
  play(copy, {opacity: 0, y: 4, duration: FAST, ease: EASE_OUT}).then(() => copy.remove())
}

type NoteHook = {el: HTMLElement; notes?: HTMLElement | null; rejoining?: boolean}

const goes: Hook = {
  mounted(this: NoteHook) {
    this.notes = this.el.parentElement
  },

  disconnected(this: NoteHook) {
    this.rejoining = true
  },

  reconnected(this: NoteHook) {
    this.rejoining = false
  },

  destroyed(this: NoteHook) {
    if (!this.rejoining) leave(this.el, this.notes)
  },
}

/** A press's wallet note: it shakes as a refusal does and fades when it goes. */
export const MotionNote = composeHooks(MotionRefusal, goes)

// A tick's stroke drawn in once, from its start to its end.
export const drawTick = (path: Element, delay = 0) =>
  play(path, {strokeDashoffset: [1, 0], delay, duration: SLOW, ease: EASE_OUT})

type TickHook = {
  el: SVGSVGElement
  scope?: Scope
  handleEvent: (event: string, callback: (payload: {id: string}) => void) => void
}

const heldOver = new Set<string>()

/**
 * A tick that marks something done, an inline `svg.motion-tick` with an id.
 * Draws itself in when the server pushes `motion:tick` for its id.
 */
export const MotionTick: Hook = {
  mounted(this: TickHook) {
    const held = heldOver.delete(this.el.id)
    const scope = createScope({root: this.el})

    this.scope = scope.add(() => {
      scope.add("draw", () => {
        if (!still(this.el)) drawTick(this.el.querySelector("path")!)
      })
    })

    this.handleEvent("motion:tick", ({id}) => {
      if (id === this.el.id && !held) this.scope?.methods.draw()
    })
  },

  disconnected(this: TickHook) {
    heldOver.add(this.el.id)
  },

  reconnected(this: TickHook) {
    heldOver.delete(this.el.id)
  },

  destroyed(this: TickHook) {
    this.scope?.revert()
  },
}

type StepHook = {el: HTMLElement; scope?: Scope; done?: boolean}

/**
 * One step of a wallet review, whose mark is a tick (`RegentsWeb.Motion.tick/1`)
 * once its `data-state` is `done`. The tick draws itself in when an update
 * first shows the step done while the reader watches. A step that is already
 * done when it first shows, when the page opens or when its connection comes
 * back shows its tick whole and still, and so does one drawn again or moved
 * in the list. The page leaves the tick's line alone while it draws, so an
 * update that lands mid-draw lets it finish.
 */
export const MotionStep: Hook = {
  mounted(this: StepHook) {
    const scope = createScope({root: this.el})

    this.scope = scope.add(() => {
      scope.add("draw", () => drawTick(this.el.querySelector(".motion-tick path")!))
    })
  },

  beforeUpdate(this: StepHook) {
    this.done = this.el.dataset.state === "done"
  },

  updated(this: StepHook) {
    if (this.done || this.el.dataset.state !== "done") return
    if (watched(this.el) && !still(this.el)) this.scope?.methods.draw()
  },

  destroyed(this: StepHook) {
    this.scope?.revert()
  },
}

const drawStepTick = (path: SVGGeometryElement) =>
  play(createDrawable(path), {draw: "0 1", duration: SLOW, ease: EASE_OUT})

export const stamp = (el: Element) =>
  play(el, {scale: {from: 1.2}, opacity: {from: 0}, duration: BASE, ease: EASE_OUT})

type DoneTickHook = {el: HTMLElement; scope?: Scope; done?: boolean}

const done = (el: HTMLElement) => el.dataset.done !== undefined

/**
 * A step's mark, which draws its tick when `data-done` flips on while the
 * reader watches (used by Keyfleet's step checklist).
 */
export const KeyfleetMotionTick: Hook = {
  mounted(this: DoneTickHook) {
    const scope = createScope({root: this.el})
    this.done = done(this.el)

    this.scope = scope.add(() => {
      scope.add("draw", () => drawStepTick(this.el.querySelector<SVGGeometryElement>("svg path")!))
    })
  },

  updated(this: DoneTickHook) {
    const now = done(this.el)
    if (now && !this.done && watched(this.el) && !still(this.el)) this.scope?.methods.draw()
    this.done = now
  },

  destroyed(this: DoneTickHook) {
    this.scope?.revert()
  },
}

type StampHook = {el: HTMLElement; scope?: Scope}

/**
 * Words that land once work finishes while the reader watches, such as
 * "You're in" once a Key bought here lands.
 */
export const MotionStamp: Hook = {
  mounted(this: StampHook) {
    const scope = createScope({root: this.el})

    this.scope = scope.add(() => {
      if (watched(this.el) && !still(this.el)) stamp(this.el)
    })
  },

  destroyed(this: StampHook) {
    this.scope?.revert()
  },
}
