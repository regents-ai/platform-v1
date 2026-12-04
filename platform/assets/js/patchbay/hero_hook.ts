/** Scroll and pointer input steer the inspection light on the optical assembly. */
import {animate, createScope, onScroll} from "animejs"
import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {Hook} from "../hook_composition"
import {still} from "../hooks/motion/shared"
import type {PatchbayHeroRenderer} from "./hero/renderer"

type PatchbayHeroHook = Hook & {
  el: HTMLElement
  island?: CanvasIslandController
  cleanup?: () => void
}

export const PatchbayHero: Hook = {
  mounted(this: PatchbayHeroHook) {
    const root = this.el

    const scope = createScope({root, mediaQueries: {reduced: "(prefers-reduced-motion: reduce)"}})
    let travel = 0
    let illuminate: (() => void) | undefined
    scope.add(() => {
      if (still(root)) return
      const sweep = {position: 0}
      animate(sweep, {
        position: [0, 1], ease: "linear",
        autoplay: onScroll({target: root, enter: "top top", leave: "bottom top", sync: true}),
        onUpdate() {
          travel = sweep.position
          root.style.setProperty("--pb-travel", String(travel))
          illuminate?.()
        },
      })
      return () => root.style.removeProperty("--pb-travel")
    })
    this.cleanup = () => scope.revert()
    this.island = createCanvasIsland<PatchbayHeroRenderer>(
      root,
      {},
      {
        canvasSelector: "[data-patchbay-hero-canvas]",
        readyFlag: "patchbayHeroReady",
        motionSensitive: true,
        continuous: false,
        maxDevicePixelRatio: 1,
        browserLoad: async (canvas, size, onDeviceLost) => {
          const {createPatchbayHeroRenderer} = await import("./hero/renderer")
          return createPatchbayHeroRenderer(canvas, size, onDeviceLost)
        },
        interact({canvas, renderer, nudge, onReady}) {
          const events = new AbortController()
          const opts = {passive: true, signal: events.signal}

          root.addEventListener(
            "pointermove",
            (event: PointerEvent) => {
              if (event.pointerType !== "mouse") return
              const rect = canvas().getBoundingClientRect()
              if (rect.width <= 0 || rect.height <= 0) return
              const x = Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width))
              const y = Math.min(1, Math.max(0, (event.clientY - rect.top) / rect.height))
              renderer()?.point([x, y])
              nudge()
            },
            opts,
          )
          root.addEventListener(
            "pointerleave",
            () => {
              renderer()?.point(null)
              nudge()
            },
            opts,
          )

          illuminate = () => {
            renderer()?.scan(travel)
            nudge()
          }
          onReady(illuminate)

          return () => {
            illuminate = undefined
            events.abort()
          }
        },
      },
    )
    this.island.mount()
  },
  disconnected(this: PatchbayHeroHook) {
    this.island?.pause()
  },
  reconnected(this: PatchbayHeroHook) {
    this.island?.resume()
  },
  destroyed(this: PatchbayHeroHook) {
    this.island?.destroy()
    this.cleanup?.()
  },
}
