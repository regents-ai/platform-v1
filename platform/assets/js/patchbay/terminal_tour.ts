import {createScope, createTimeline, onScroll, stagger} from "animejs"
import {still} from "../hooks/motion/shared"

type TourHook = {el: HTMLElement; cleanup?: () => void}

export const PatchbayTerminalTour = {
  mounted(this: TourHook) {
    const root = this.el
    const chapters = Array.from(root.querySelectorAll<HTMLElement>("[data-chapter]"))
    const scenes = Array.from(root.querySelectorAll<HTMLElement>("[data-scene]"))
    const copies = Array.from(root.querySelectorAll<HTMLElement>(".pb-story__copy"))
    const scope = createScope({
      root,
      mediaQueries: {reduced: "(prefers-reduced-motion: reduce)", contrast: "(forced-colors: active)"},
    })

    scope.add(() => {
      if (still(root) || getComputedStyle(root).getPropertyValue("--pb-can-scrub").trim() !== "1") return
      root.dataset.scrub = ""
      const readingLine = parseFloat(getComputedStyle(copies[0]).top)
      // Long or enlarged text needs to scroll freely past the picture.
      if (copies.some(copy => readingLine + copy.offsetHeight > window.innerHeight)) {
        delete root.dataset.scrub
        return
      }

      // Measure the words in normal flow. Their sticky children can already be
      // pinned when someone follows a link or scrolls back to the page.
      const origin = root.getBoundingClientRect().top
      const starts = chapters.map(chapter => chapter.getBoundingClientRect().top - origin)
      const first = starts[0]
      const last = starts[starts.length - 1]
      const timeline = createTimeline({
        defaults: {ease: "linear"},
        autoplay: onScroll({
          target: root,
          enter: {target: first, container: readingLine},
          leave: {target: last, container: readingLine},
          sync: true,
        }),
      })

      // A pixel of scrolling maps to a unit of timeline. Each picture settles
      // as its corresponding words reach the reading line, in either direction.
      for (let i = 1; i < chapters.length; i++) {
        const end = starts[i] - first
        const fade = Math.min(210, (starts[i] - starts[i - 1]) * 0.4)
        timeline.add(scenes[i - 1], {opacity: [1, 0], duration: fade * 0.65}, end - fade)
        timeline.add(scenes[i], {opacity: [0, 1], duration: fade * 0.8}, end - fade * 0.8)
        timeline.label(chapters[i].dataset.chapter!, end)

        const details = scenes[i].querySelectorAll("[data-tour-detail]")
        timeline.add(details, {
          y: [6, 0],
          duration: fade * 0.35,
          delay: stagger(fade * 0.12),
          ease: "outQuad",
        }, end - fade * 0.65)
      }
      return () => { delete root.dataset.scrub }
    })

    // Re-measure line wraps and the phone/desktop layout after resizing.
    // Observing the reading column also picks up enlarged or swapped fonts.
    let frame = 0
    const refresh = () => {
      cancelAnimationFrame(frame)
      frame = requestAnimationFrame(() => scope.refresh())
    }
    const observer = new ResizeObserver(refresh)
    for (const item of [...chapters, ...copies]) observer.observe(item)
    window.addEventListener("resize", refresh)
    this.cleanup = () => {
      window.removeEventListener("resize", refresh)
      observer.disconnect()
      cancelAnimationFrame(frame)
      scope.revert()
    }
  },

  destroyed(this: TourHook) { this.cleanup?.() },
}
