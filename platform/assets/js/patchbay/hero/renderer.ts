/**
 * Draws the Patchbay marketing hero backdrop with WebGPU through vgpu 0.6 on
 * the page's shared WebGPU device (`value_cards/page_device.ts`).
 *
 * Loaded lazily by `hero_hook.ts` only when the hero is visible, WebGPU is
 * available, and reduced motion is off. Never owns a loop, observer, or DPR
 * policy — `canvas_island.ts` owns all lifecycle guarantees.
 */
import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"

import type {IslandRenderer} from "../../canvas_island"
import {pageDevice} from "../../value_cards/page_device"
import {heroUniforms, patchbayHeroWgsl, type PatchbayHeroPalette} from "./shader"

export type PatchbayHeroRenderer = IslandRenderer & {
  /** Pointer location across the hero (0..1, y down), or null once it leaves. */
  point(at: readonly [number, number] | null): void
  /** Updates linear-light theme colours after a dark/light theme switch. */
  paint(palette: PatchbayHeroPalette): void
  /** Holds time still when `canvas_island.ts` reports sustained frame strain. */
  hold(strained: boolean): void
}

const POINTER_EASE = 0.1
const POINTER_CLOSE = 0.002

export async function createPatchbayHeroRenderer(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
  initialPalette: PatchbayHeroPalette,
): Promise<PatchbayHeroRenderer> {
  let disposed = false
  const onLost = () => {
    if (!disposed) onDeviceLost()
  }

  const shared = await pageDevice.join(onLost)
  const {gpu} = shared
  let stage: ReturnType<typeof surface> | undefined
  let pass: ReturnType<typeof effect> | undefined

  try {
    stage = surface(gpu, canvas, {
      autoResize: false,
      alphaMode: "opaque",
      label: "patchbay-hero",
    })
    stage.resize([size[0], size[1]])

    const output = stage
    let width = size[0]
    let height = size[1]
    let palette = initialPalette
    let held = false
    let lastTick: number | undefined
    let seconds = 12 + Math.random() * 18

    const now = {x: 0.5, y: 0.45, z: 0}
    const target = {x: 0.5, y: 0.45, z: 0}

    const buildUniforms = () =>
      heroUniforms({
        width,
        height,
        scale: width / Math.max(1, canvas.clientWidth),
        seconds,
        pointer: [now.x, now.y, now.z],
        palette,
      })

    const shader = effect(gpu, prepareShader(patchbayHeroWgsl, "patchbay_hero.wgsl"), {
      label: "patchbay-hero.pass",
      set: buildUniforms(),
    })
    pass = shader
    await shader.compile(output)

    return {
      point(at) {
        if (!at) {
          target.z = 0
          return
        }
        if (now.z < 0.01) {
          now.x = at[0]
          now.y = at[1]
        }
        target.x = at[0]
        target.y = at[1]
        target.z = 1
      },
      paint(next) {
        palette = next
      },
      hold(strained) {
        held = strained
        if (strained) lastTick = undefined
      },
      resize(nextWidth, nextHeight) {
        width = nextWidth
        height = nextHeight
        output.resize([width, height])
      },
      step(snap) {
        let moved = false
        for (const key of ["x", "y", "z"] as const) {
          const gap = target[key] - now[key]
          if (gap === 0) continue
          now[key] = snap || Math.abs(gap) < POINTER_CLOSE ? target[key] : now[key] + gap * POINTER_EASE
          moved = true
        }
        if (held) return moved
        const current = performance.now()
        if (lastTick !== undefined) {
          const dt = Math.min(0.1, Math.max(0, (current - lastTick) / 1000))
          seconds += dt
        }
        lastTick = current
        return true
      },
      present() {
        shader.set(buildUniforms())
        frame(gpu, current => current.pass(output, shader))
      },
      settled() {
        return gpu.settled()
      },
      dispose() {
        if (disposed) return
        disposed = true
        shader.dispose()
        output.dispose()
        pageDevice.leave(shared, onLost)
      },
    }
  } catch (error) {
    disposed = true
    pass?.dispose()
    stage?.dispose()
    pageDevice.leave(shared, onLost)
    throw error
  }
}
