import {createScope, createTimeline, onScroll} from "animejs"
import {still} from "../hooks/motion/shared"

type TourHook = {el: HTMLElement; cleanup?: () => void; refresh?: () => void}

export const PatchbayTerminalTour = {
  mounted(this: TourHook) {
    const root = this.el
    const chapters = Array.from(root.querySelectorAll<HTMLElement>("[data-chapter]"))
    const scenes = Array.from(root.querySelectorAll<HTMLElement>("[data-scene]"))
    const copies = chapters.map(el => el.querySelector<HTMLElement>(".pb-story__copy")!)
    const scope = createScope({
      root,
      mediaQueries: {reduced: "(prefers-reduced-motion: reduce)", contrast: "(forced-colors: active)"},
    })

    scope.add(() => {
      if (still(root) || getComputedStyle(root).getPropertyValue("--pb-can-scrub").trim() !== "1") {
        delete root.dataset.scrub
        return
      }
      root.dataset.scrub = ""
      const line = parseFloat(getComputedStyle(chapters[0]).scrollMarginTop)
      if (window.innerHeight - line < parseFloat(getComputedStyle(document.documentElement).fontSize) * 12) {
        delete root.dataset.scrub
        return
      }

      for (const copy of copies) copy.toggleAttribute("data-long", line + copy.offsetHeight > innerHeight - 12)
      const origin = root.getBoundingClientRect().top
      const starts = chapters.map(chapter => chapter.getBoundingClientRect().top - origin)
      const first = starts[0]
      const tail = Math.min(200, window.innerHeight / 4)
      const end = starts[starts.length - 1] - first + tail
      const switches = starts.slice(1).map((start, i) => start - first - Math.min(230, (start - starts[i]) / 3) / 2)
      const selectScene = (time: number) => {
        const current = switches.filter(at => time >= at).length
        scenes.forEach((scene, i) => { if (scene.inert !== (i !== current)) scene.inert = i !== current })
      }
      const timeline = createTimeline({
        defaults: {ease: "linear"},
        autoplay: onScroll({
          target: root, enter: {target: first, container: line},
          leave: {target: first + end, container: line}, sync: true,
        }),
        onUpdate: animation => selectScene(animation.currentTime),
      })
      scenes.forEach((scene, i) => {
        const at = starts[i] - first
        const until = i + 1 < starts.length ? starts[i + 1] - first : end
        timeline.add(scene, {"--pb-travel": [0, 1], duration: until - at}, at)
        if (i === 0) return
        const fade = Math.min(230, (starts[i] - starts[i - 1]) / 3)
        timeline.add(scenes[i - 1], {opacity: [1, 0], duration: fade}, at - fade)
        timeline.add(scene, {opacity: [0, 1], duration: fade}, at - fade)
      })
      // Rebuilding after a disclosure or resize must preserve the reader's current contact.
      const position = Math.max(0, Math.min(end, line - origin - first))
      timeline.seek(position)
      selectScene(position)
      return () => {
        copies.forEach(copy => copy.removeAttribute("data-long"))
        scenes.forEach(scene => { scene.inert = false })
      }
    })

    const events = new AbortController()
    const opts = {signal: events.signal}
    const caption = (chapter: HTMLElement, scene: HTMLElement) => {
      const open = chapter.querySelector<HTMLDetailsElement>("details[open]")
      const selected = open?.querySelector(".pb-record-title")
      scene.querySelectorAll<HTMLButtonElement>("[data-contact]").forEach(button => {
        button.setAttribute("aria-pressed", String(button.getAttribute("aria-controls") === open?.id))
      })
      const display = scene.querySelector<HTMLElement>("[data-record-caption]")!
      display.textContent = (selected || chapter.querySelector(".pb-source span"))?.textContent?.trim() ?? ""
    }
    chapters.forEach((chapter, i) => {
      const scene = scenes[i]
      const contacts = scene.querySelector<HTMLElement>("[data-contacts]")!
      contacts.hidden = false
      contacts.addEventListener("click", event => {
        const contact = (event.target as Element).closest<HTMLButtonElement>("[data-contact]")
        if (contact) {
          const rows = chapter.querySelectorAll<HTMLDetailsElement>("[data-record]")
          rows[Number(contact.dataset.contact)].open = true
          caption(chapter, scene)
        }
      }, opts)
      chapter.addEventListener("toggle", () => caption(chapter, scene), {...opts, capture: true})
    })

    for (const scene of scenes) {
      const button = scene.querySelector<HTMLButtonElement>("[data-lens]")!
      button.hidden = false
      let x = 50, y = 50
      const pan = (nextX: number, nextY: number) => {
        x = Math.min(100, Math.max(0, nextX))
        y = Math.min(100, Math.max(0, nextY))
        scene.style.setProperty("--pb-look-x", x + "%")
        scene.style.setProperty("--pb-look-y", y + "%")
      }
      button.addEventListener("click", () => {
        const enabled = scene.toggleAttribute("data-zoom")
        button.setAttribute("aria-pressed", String(enabled))
        pan(50,50)
      }, opts)
      const art = scene.querySelector<HTMLElement>(".pb-scene__art")!
      const point = (event: PointerEvent) => {
        if (!scene.hasAttribute("data-zoom")) return
        const box = art.getBoundingClientRect()
        pan((event.clientX - box.left) * 100 / box.width, (event.clientY - box.top) * 100 / box.height)
      }
      art.addEventListener("pointerdown", point, opts)
      art.addEventListener("pointermove", event => { if (event.pointerType !== "touch") point(event) }, opts)
      button.addEventListener("keydown", event => {
        if (!scene.hasAttribute("data-zoom")) return
        switch (event.key) {
          case "ArrowLeft": pan(x - 12.5,y); break
          case "ArrowRight": pan(x + 12.5,y); break
          case "ArrowUp": pan(x,y - 12.5); break
          case "ArrowDown": pan(x,y + 12.5); break
          case "Escape": button.click(); break
          default: return
        }
        event.preventDefault()
      }, opts)
    }

    let frame = 0
    const refresh = () => {
      cancelAnimationFrame(frame)
      frame = requestAnimationFrame(() => scope.refresh())
    }
    const observer = new ResizeObserver(refresh)
    // Only an earlier chapter can move the next chapter’s reading line.
    for (const chapter of chapters.slice(0, -1)) observer.observe(chapter)
    const copyObserver = new ResizeObserver(() => {
      if (!root.hasAttribute("data-scrub")) return
      const line = parseFloat(getComputedStyle(chapters[0]).scrollMarginTop)
      for (const copy of copies) copy.toggleAttribute("data-long", line + copy.offsetHeight > innerHeight - 12)
    })
    for (const copy of copies) copyObserver.observe(copy)
    window.addEventListener("resize", refresh, opts)
    this.refresh = () => {
      chapters.forEach((chapter,i) => caption(chapter,scenes[i]))
      refresh()
    }
    this.cleanup = () => {
      events.abort()
      observer.disconnect()
      copyObserver.disconnect()
      cancelAnimationFrame(frame)
      scope.revert()
      delete root.dataset.scrub
    }
  },
  updated(this: TourHook) { this.refresh?.() },
  destroyed(this: TourHook) { this.cleanup?.() },
}
