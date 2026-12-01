/**
 * LiveView hook for the Patchbay marketing hero (`phero--patchbay-gpu`).
 *
 * Wraps the lazy-loaded vgpu 0.6 renderer in the shared `createCanvasIsland`
 * controller so reduced-motion fallback, WebGPU detection, DPR/pixel capping,
 * intersection/visibility pausing, Low Power strain holding, and device-loss
 * recovery stay uniform with the rest of regents.sh.
 */
import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {Hook} from "../hook_composition"
import type {PatchbayHeroRenderer} from "./hero/renderer"
import type {PatchbayHeroPalette} from "./hero/shader"

type PatchbayHeroHook = Hook & {
  el: HTMLElement
  island?: CanvasIslandController
}

const isLightTheme = (): boolean => {
  const theme = document.documentElement.dataset.theme
  if (theme === "light") return true
  if (theme === "dark") return false
  return window.matchMedia("(prefers-color-scheme: light)").matches
}

const readPalette = (root: HTMLElement): PatchbayHeroPalette => {
  const style = getComputedStyle(root)
  const read = (name: string) => style.getPropertyValue(name).trim()
  return {
    ground: read("--pb-hero-ground"),
    depth: read("--pb-hero-depth"),
    accent: read("--pb-hero-accent"),
    sheen: read("--pb-hero-sheen"),
    isLight: isLightTheme(),
  }
}

export const PatchbayHero: Hook = {
  mounted(this: PatchbayHeroHook) {
    const root = this.el

    this.island = createCanvasIsland<PatchbayHeroRenderer>(
      root,
      {},
      {
        canvasSelector: "[data-patchbay-hero-canvas]",
        readyFlag: "patchbayHeroReady",
        motionSensitive: true,
        continuous: true,
        browserLoad: async (canvas, size, onDeviceLost) => {
          const {createPatchbayHeroRenderer} = await import("./hero/renderer")
          return createPatchbayHeroRenderer(canvas, size, onDeviceLost, readPalette(root))
        },
        interact({canvas, renderer, nudge, onReady, onStrain}) {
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

          const repaint = () => {
            renderer()?.paint(readPalette(root))
            nudge()
          }
          onReady(repaint)
          onStrain(strained => {
            renderer()?.hold(strained)
            if (!strained) nudge()
          })

          const themeObserver = new MutationObserver(repaint)
          themeObserver.observe(document.documentElement, {
            attributes: true,
            attributeFilter: ["data-theme"],
          })
          const schemeQuery = window.matchMedia("(prefers-color-scheme: light)")
          schemeQuery.addEventListener("change", repaint, {signal: events.signal})

          return () => {
            events.abort()
            themeObserver.disconnect()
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
  },
}
