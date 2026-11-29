/**
 * A decorative canvas the browser owns, and every reason not to draw on it.
 *
 * Every GPU island across the site shares this lifecycle: bounded drawing buffer
 * size (DPR, pixel budget, and WebGPU 8192px texture-side cap), intersection &
 * visibility pause, reduced-motion retreat, Low Power / slow-frame strain
 * detection (`onStrain`), and device-loss recovery.
 */

type RequestFrame = (callback: FrameRequestCallback) => number
type CancelFrame = (handle: number) => void

export type MediaQuery = {
  readonly matches: boolean
  addEventListener(type: "change", listener: () => void): void
  removeEventListener(type: "change", listener: () => void): void
}

/** What an island asks of the renderer behind it: a size, a frame, and a way out. */
export type IslandRenderer = {
  resize(width: number, height: number): void
  /** Advances the easing one frame, or snaps it home. True when the picture moved. */
  step(snap: boolean): boolean
  present(): void
  /** Resolves once the work submitted so far has finished on the GPU. */
  settled(): Promise<void>
  dispose(): void
}

export type LoadRenderer<Renderer extends IslandRenderer> = (
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
) => Promise<Renderer>

export type CanvasIslandOptions<Renderer extends IslandRenderer> = {
  cancelFrame?: CancelFrame
  devicePixelRatio?: () => number
  loadRenderer?: LoadRenderer<Renderer>
  motionQuery?: () => MediaQuery
  requestFrame?: RequestFrame
  supportsWebGpu?: () => boolean
}

export type CanvasIslandController = {
  mount(): void
  pause(): void
  resume(): void
  destroy(): void
}

/** What the island lends to whatever wants to steer the picture inside it. */
type IslandInteraction<Renderer extends IslandRenderer> = {
  readonly root: HTMLElement
  canvas(): HTMLCanvasElement
  renderer(): Renderer | undefined
  /** Gives the easing its full budget again and asks for a frame. */
  nudge(): void
  /** Registers work to run each time a renderer lands, before its first frame. */
  onReady(compose: () => void): void
  /**
   * Registers work to run once a continuous picture receives too few frames
   * (`true`), and when it is given another chance after the tab returns (`false`).
   */
  onStrain(hold: (strained: boolean) => void): void
}

type IslandKind<Renderer extends IslandRenderer> = {
  /** The canvas inside the island root. */
  readonly canvasSelector: string
  /**
   * Dataset flag on the root: "true" once a first frame really landed, "false" once
   * the island knows it will not draw here, and absent while that is still open.
   */
  readonly readyFlag: string
  readonly browserLoad: LoadRenderer<Renderer>
  /** A picture that moves is never drawn for a visitor who asked for less of it. */
  readonly motionSensitive: boolean
  /** A picture that keeps moving by itself never runs out of frames to settle in. */
  readonly continuous: boolean
  /**
   * The sharpest the picture is drawn, in device pixels per CSS pixel. A small
   * picture may go past the usual ceiling; the pixel budget still holds.
   */
  readonly maxDevicePixelRatio?: number
  /**
   * The most device pixels the picture is drawn with. A large picture of hairlines
   * (the icon sheet) may ask for more than the usual budget, or it draws soft.
   */
  readonly maxDrawingBufferPixels?: number
  /** Listeners the island keeps for as long as it is watching. */
  interact?(island: IslandInteraction<Renderer>): () => void
}

/** Resolution ceilings. The picture is decorative; a 4K backing store is not. */
export const MAX_DEVICE_PIXEL_RATIO = 1.5
export const MAX_DRAWING_BUFFER_PIXELS = 1_500_000
/** The longest side every WebGPU device draws to (its default `maxTextureDimension2D`). */
export const MAX_DRAWING_BUFFER_SIDE = 8192

/** Frames the easing may spend settling after the pointer stops moving. */
export const EASING_FRAME_LIMIT = 24

/**
 * When three in four of a 90-frame stretch arrive slower than 40fps (e.g., Low
 * Power Mode or heavy load), continuous islands are asked to hold still.
 */
export const STRAIN_WINDOW_FRAMES = 90
const SLOW_FRAME_MS = 1000 / 40
const STRAINED_SHARE = 0.75

/**
 * Devices the island will ask for again after one it was drawing on is lost.
 */
export const DEVICE_RECOVERY_LIMIT = 3

/**
 * Backing-store size for a CSS box, capped on device pixel ratio, total pixels and
 * the longest side a device draws to. Both axes take the same scale, so the picture
 * never stretches.
 */
export function drawingBufferSize(
  width: number,
  height: number,
  devicePixelRatio: number,
  maxDevicePixelRatio: number = MAX_DEVICE_PIXEL_RATIO,
  maxPixels: number = MAX_DRAWING_BUFFER_PIXELS,
): readonly [number, number] {
  const ratio = Math.min(maxDevicePixelRatio, Math.max(1, devicePixelRatio))
  const requested = width * height * ratio * ratio
  const maxSide = Math.max(width, height) * ratio
  const fit = Math.min(
    requested > maxPixels ? Math.sqrt(maxPixels / requested) : 1,
    maxSide > MAX_DRAWING_BUFFER_SIDE ? MAX_DRAWING_BUFFER_SIDE / maxSide : 1,
  )
  return [
    Math.max(1, Math.floor(width * ratio * fit)),
    Math.max(1, Math.floor(height * ratio * fit)),
  ]
}

const browserRequestFrame: RequestFrame = callback => window.requestAnimationFrame(callback)
const browserCancelFrame: CancelFrame = handle => window.cancelAnimationFrame(handle)

/**
 * Watches one canvas and draws on it only when that is worth doing.
 */
export const createCanvasIsland = <Renderer extends IslandRenderer>(
  root: HTMLElement,
  options: CanvasIslandOptions<Renderer>,
  kind: IslandKind<Renderer>,
): CanvasIslandController => {
  const cancelFrame = options.cancelFrame ?? browserCancelFrame
  const devicePixelRatio = options.devicePixelRatio ?? (() => window.devicePixelRatio || 1)
  const loadRenderer = options.loadRenderer ?? kind.browserLoad
  const motionQuery =
    options.motionQuery ?? (() => window.matchMedia("(prefers-reduced-motion: reduce)"))
  const requestFrame = options.requestFrame ?? browserRequestFrame
  const supportsWebGpu = options.supportsWebGpu ?? (() => Boolean(navigator.gpu))

  const canvas = () => root.querySelector<HTMLCanvasElement>(kind.canvasSelector)!

  const motion = motionQuery()

  let generation = 0
  let renderer: Renderer | undefined
  let release: (() => void) | undefined
  let startFrame: number | undefined
  let startingGeneration: number | undefined
  let renderFrame: number | undefined
  let pendingSize: readonly [number, number] | undefined
  let pendingPresent = false
  let confirming = false
  let easingFrames = 0
  let recoveries = 0
  let compose: (() => void) | undefined
  let strain: ((strained: boolean) => void) | undefined
  let strained = false
  let lastFrameAt: number | undefined
  let pacedFrames = 0
  let slowFrames = 0

  let mounted = false
  let retired = false
  let awake = true
  let onscreen = false
  let visible = true
  let motionAllowed = true

  /** Nothing is scheduled, imported or drawn unless all of these hold. */
  const active = () => mounted && !retired && awake && visible && onscreen && motionAllowed

  const motionPermits = () => !kind.motionSensitive || !motion.matches

  /**
   * The canvas's own box from layout. A transform round the island, such as a panel
   * growing in, changes how big it looks for a moment, never how big it is drawn.
   */
  const measure = (): readonly [number, number] => {
    const view = canvas()
    return drawingBufferSize(
      view.clientWidth,
      view.clientHeight,
      devicePixelRatio(),
      kind.maxDevicePixelRatio,
      kind.maxDrawingBufferPixels,
    )
  }

  const stopFrame = () => {
    if (renderFrame !== undefined) cancelFrame(renderFrame)
    renderFrame = undefined
    lastFrameAt = undefined
  }

  const stopStart = () => {
    if (startFrame !== undefined) cancelFrame(startFrame)
    startFrame = undefined
  }

  const schedule = () => {
    if (renderFrame !== undefined || !renderer || !active()) return
    renderFrame = requestFrame(tick)
  }

  const invalidate = () => {
    pendingPresent = true
    schedule()
  }

  const scheduleStart = () => {
    if (startFrame !== undefined || startingGeneration === generation || renderer) return
    const started = generation
    startFrame = requestFrame(() => {
      startFrame = requestFrame(() => {
        startFrame = undefined
        startingGeneration = started
        void start(started)
      })
    })
  }

  const sync = () => {
    if (!active()) {
      stopStart()
      stopFrame()
      if (!renderer) generation += 1
      return
    }
    if (renderer) invalidate()
    else scheduleStart()
  }

  const retreat = () => {
    generation += 1
    confirming = false
    pendingPresent = false
    easingFrames = 0
    delete root.dataset[kind.readyFlag]
    stopStart()
    stopFrame()
    renderer?.dispose()
    renderer = undefined
  }

  const retire = () => {
    retired = true
    release?.()
    release = undefined
    retreat()
    root.dataset[kind.readyFlag] = "false"
  }

  const deviceLost = () => {
    if (recoveries >= DEVICE_RECOVERY_LIMIT) {
      retire()
      return
    }
    recoveries += 1
    retreat()
    sync()
  }

  const confirmFirstFrame = () => {
    confirming = true
    const drawn = generation
    void renderer!.settled().then(
      () => {
        if (drawn !== generation) return
        root.dataset[kind.readyFlag] = "true"
        recoveries = 0
      },
      () => {
        if (drawn === generation) deviceLost()
      },
    )
  }

  const pace = (time: number) => {
    const since = lastFrameAt === undefined ? undefined : time - lastFrameAt
    lastFrameAt = time
    if (strained || since === undefined) return
    pacedFrames += 1
    if (since > SLOW_FRAME_MS) slowFrames += 1
    if (pacedFrames < STRAIN_WINDOW_FRAMES) return
    strained = slowFrames >= pacedFrames * STRAINED_SHARE
    pacedFrames = 0
    slowFrames = 0
    if (strained) strain?.(true)
  }

  const relieve = () => {
    strained = false
    pacedFrames = 0
    slowFrames = 0
    strain?.(false)
  }

  function tick(time: number): void {
    renderFrame = undefined
    draw(time)
    if (renderFrame === undefined) lastFrameAt = undefined
  }

  function draw(time: number): void {
    if (!renderer) return
    if (kind.continuous) pace(time)
    if (pendingSize) {
      renderer.resize(pendingSize[0], pendingSize[1])
      pendingSize = undefined
      pendingPresent = true
    }
    easingFrames += 1
    const last = !kind.continuous && easingFrames >= EASING_FRAME_LIMIT
    const moved = renderer.step(last)
    if (!moved && !pendingPresent) return
    pendingPresent = false
    renderer.present()
    if (!confirming) confirmFirstFrame()
    if (moved && !last) schedule()
  }

  const attach = (): (() => void) => {
    const resizeObserver = new ResizeObserver(() => {
      pendingSize = measure()
      invalidate()
    })
    const intersectionObserver = new IntersectionObserver(entries => {
      onscreen = entries.at(-1)?.isIntersecting ?? onscreen
      sync()
    })
    const onVisibilityChange = () => {
      visible = !document.hidden
      if (visible && strained) relieve()
      sync()
    }

    resizeObserver.observe(canvas())
    intersectionObserver.observe(root)
    document.addEventListener("visibilitychange", onVisibilityChange)
    const releaseInteraction = kind.interact?.({
      root,
      canvas,
      renderer: () => renderer,
      nudge: () => {
        easingFrames = 0
        invalidate()
      },
      onReady: work => void (compose = work),
      onStrain: hold => void (strain = hold),
    })

    return () => {
      resizeObserver.disconnect()
      intersectionObserver.disconnect()
      document.removeEventListener("visibilitychange", onVisibilityChange)
      releaseInteraction?.()
      compose = undefined
      strain = undefined
    }
  }

  const start = async (started: number) => {
    const loaded = await loadRenderer(canvas(), measure(), () => {
      if (started === generation) deviceLost()
    }).catch(() => undefined)
    if (started !== generation) {
      loaded?.dispose()
      return
    }
    if (!loaded) {
      retire()
      return
    }
    renderer = loaded
    compose?.()
    invalidate()
  }

  const onMotionChange = () => {
    motionAllowed = motionPermits()
    if (!motionAllowed) retreat()
    sync()
  }

  return {
    mount() {
      if (release) return
      if (!supportsWebGpu()) {
        root.dataset[kind.readyFlag] = "false"
        return
      }
      mounted = true
      retired = false
      recoveries = 0
      strained = false
      lastFrameAt = undefined
      pacedFrames = 0
      slowFrames = 0
      awake = true
      onscreen = false
      visible = !document.hidden
      motionAllowed = motionPermits()
      if (kind.motionSensitive) motion.addEventListener("change", onMotionChange)
      release = attach()
      sync()
    },
    pause() {
      awake = false
      sync()
    },
    resume() {
      awake = true
      sync()
    },
    destroy() {
      mounted = false
      if (kind.motionSensitive) motion.removeEventListener("change", onMotionChange)
      release?.()
      release = undefined
      retreat()
    },
  }
}
