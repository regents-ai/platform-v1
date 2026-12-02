import {animate, createScope} from "animejs"

import {createCanvasIsland} from "../canvas_island"
import type {Hook} from "../hook_composition"
import {still} from "./motion/shared"
import type {PaperMapRenderer} from "../paper_map/renderer"

type Point = {x: number; y: number}
type Camera = Point & {zoom: number}
type MapHook = {
  el: HTMLElement
  pushEvent(event: string, payload: object): void
  pauseMap?: () => void
  resumeMap?: () => void
  disposeMap?: () => void
}

const home = {x: 0, y: 0, zoom: 1}
const minimum = 0.8
const maximum = 4
const nodeSelector = "[data-map-paper]"
const distance = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y)
const midpoint = (a: Point, b: Point) => ({x: (a.x + b.x) / 2, y: (a.y + b.y) / 2})
const clamp = (value: number, low: number, high: number) => Math.max(low, Math.min(high, value))

export const PaperMap: Hook = {
  mounted(this: MapHook) {
    const root = this.el
    const view = root.querySelector<HTMLElement>("[data-map-viewport]")
    const svg = root.querySelector<SVGSVGElement>("[data-map-svg]")
    const world = root.querySelector<SVGGElement>("[data-map-world]")
    const tip = root.querySelector<HTMLElement>("[data-map-tip]")
    const title = tip?.querySelector("[data-map-tip-title]")
    const meta = tip?.querySelector("[data-map-tip-meta]")
    const zoom = root.querySelector<HTMLOutputElement>("[data-map-zoom]")
    if (!view || !svg || !world || !tip || !title || !meta || !zoom) return

    const listeners = new AbortController()
    const options = {signal: listeners.signal}
    const scope = createScope({root})
    const camera: Camera = {...home}
    let tween: ReturnType<typeof animate> | undefined
    let paintGpu = () => {}
    let connected = true
    let dragged = false
    let pointerStart: Point | undefined
    const pointers = new Map<number, Point>()

    const hideTip = () => { tip.hidden = true }
    const render = () => {
      world.setAttribute("transform", `translate(${camera.x} ${camera.y}) scale(${camera.zoom})`)
      zoom.value = `${Math.round(camera.zoom * 100)}%`
      paintGpu()
    }

    const island = createCanvasIsland<PaperMapRenderer>(root, {}, {
      canvasSelector: "[data-map-canvas]",
      readyFlag: "mapReady",
      browserLoad: async (canvas, size, onDeviceLost) => {
        const {loadPaperMapRenderer} = await import("../paper_map/renderer")
        return loadPaperMapRenderer(canvas, size, onDeviceLost)
      },
      motionSensitive: true,
      continuous: false,
      interact(context) {
        const update = () => context.renderer()?.setView(camera.x, camera.y, camera.zoom)
        context.onReady(update)
        paintGpu = () => {
          update()
          context.nudge()
        }
        return () => { paintGpu = () => {} }
      },
    })

    const move = (next: Camera, animateView = false) => {
      tween?.cancel()
      hideTip()
      const limit = 350 * next.zoom
      const to = {...next, x: clamp(next.x, -limit, limit), y: clamp(next.y, -limit, limit)}
      if (!animateView || still(root)) {
        Object.assign(camera, to)
        render()
        return
      }

      scope.add(() => {
        tween = animate(camera, {...to, duration: 220, ease: "outQuint", onUpdate: render})
      })
    }

    const zoomAt = (factor: number, focus: Point, animateView = false) => {
      const next = clamp(camera.zoom * factor, minimum, maximum)
      const scale = next / camera.zoom
      move({
        x: focus.x - (focus.x - camera.x) * scale,
        y: focus.y - (focus.y - camera.y) * scale,
        zoom: next,
      }, animateView)
    }

    const worldPoint = (point: Point) => {
      const matrix = svg.getScreenCTM()
      return matrix ? new DOMPoint(point.x, point.y).matrixTransform(matrix.inverse()) : point
    }

    const paper = (target: EventTarget | null) =>
      target instanceof Element ? target.closest<SVGAElement>(nodeSelector) : null

    const showTip = (node: SVGAElement) => {
      if (dragged && pointers.size) return
      const bounds = root.getBoundingClientRect()
      const point = node.getBoundingClientRect()
      const x = point.left + point.width / 2 - bounds.left
      const y = point.top + point.height / 2 - bounds.top
      title.textContent = node.dataset.title ?? ""
      meta.textContent = [node.dataset.byline, node.dataset.date].filter(Boolean).join(" · ")
      tip.hidden = false
      const margin = 12
      tip.style.left = `${clamp(x - tip.offsetWidth / 2, margin, bounds.width - tip.offsetWidth - margin)}px`
      const above = y - tip.offsetHeight - 15
      tip.style.top = `${above > margin ? above : y + 15}px`
    }

    view.addEventListener("pointerover", event => {
      const node = paper(event.target)
      if (node && event.pointerType === "mouse") showTip(node)
    }, options)

    view.addEventListener("pointerout", event => {
      if (paper(event.target) !== paper(event.relatedTarget)) hideTip()
    }, options)

    view.addEventListener("focusin", event => {
      const node = paper(event.target)
      if (!node) return
      const bounds = view.getBoundingClientRect()
      const point = node.getBoundingClientRect()
      if (point.left < bounds.left || point.right > bounds.right ||
          point.top < bounds.top || point.bottom > bounds.bottom) {
        const center = worldPoint(midpoint({x: bounds.left, y: bounds.top}, {x: bounds.right, y: bounds.bottom}))
        const target = worldPoint({x: point.left + point.width / 2, y: point.top + point.height / 2})
        move({...camera, x: camera.x + center.x - target.x, y: camera.y + center.y - target.y})
      }
      showTip(node)
    }, options)
    view.addEventListener("focusout", hideTip, options)

    view.addEventListener("click", event => {
      const node = paper(event.target)
      if (!node || !connected || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
      event.preventDefault()
      if (dragged && event.detail) return
      node.focus({preventScroll: true})
      hideTip()
      this.pushEvent("open_map_paper", {id: node.dataset.mapPaper})
    }, options)

    view.addEventListener("pointerdown", event => {
      if (event.button !== 0 || pointers.size >= 2) return
      tween?.cancel()
      const position = {x: event.clientX, y: event.clientY}
      if (!pointers.size) {
        dragged = false
        pointerStart = position
      }
      pointers.set(event.pointerId, position)
      if (pointers.size === 2) {
        dragged = true
        for (const id of pointers.keys()) view.setPointerCapture(id)
        hideTip()
      }
    }, options)
    view.addEventListener("dragstart", event => event.preventDefault(), options)

    view.addEventListener("pointermove", event => {
      const previous = pointers.get(event.pointerId)
      if (!previous) return
      const current = {x: event.clientX, y: event.clientY}
      const other = Array.from(pointers).find(([id]) => id !== event.pointerId)?.[1]
      if (!dragged) {
        if (!pointerStart || distance(pointerStart, current) < 4) return
        dragged = true
        view.setPointerCapture(event.pointerId)
      }
      pointers.set(event.pointerId, current)
      view.dataset.dragging = "true"
      const from = worldPoint(other ? midpoint(previous, other) : previous)
      const to = worldPoint(other ? midpoint(current, other) : current)
      const next = other
        ? clamp(camera.zoom * distance(current, other) / Math.max(1, distance(previous, other)), minimum, maximum)
        : camera.zoom
      const scale = next / camera.zoom
      move({x: to.x - (from.x - camera.x) * scale, y: to.y - (from.y - camera.y) * scale, zoom: next})
    }, options)

    const release = (event: PointerEvent) => {
      pointers.delete(event.pointerId)
      if (!pointers.size) delete view.dataset.dragging
    }
    for (const event of ["pointerup", "pointercancel"] as const) {
      view.addEventListener(event, release, options)
    }
    view.addEventListener("lostpointercapture", event => {
      if (event.target === view) release(event)
    }, options)
    view.addEventListener("pointerleave", event => {
      if (!view.hasPointerCapture(event.pointerId)) release(event)
    }, options)

    view.addEventListener("wheel", event => {
      event.preventDefault()
      const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? view.clientHeight : 1
      zoomAt(Math.exp(-event.deltaY * unit * 0.0017), worldPoint({x: event.clientX, y: event.clientY}))
    }, {...options, passive: false})

    root.addEventListener("click", event => {
      const control = event.target instanceof Element ? event.target.closest<HTMLElement>("[data-map-control]") : null
      if (!control) return
      if (control.dataset.mapControl === "reset") move(home, event.detail > 0)
      else zoomAt(control.dataset.mapControl === "in" ? 1.25 : 0.8, home, event.detail > 0)
    }, options)

    view.addEventListener("keydown", event => {
      if (event.target !== view) return
      const deltas: Record<string, Point> = {
        ArrowLeft: {x: 38, y: 0}, ArrowRight: {x: -38, y: 0},
        ArrowUp: {x: 0, y: 38}, ArrowDown: {x: 0, y: -38},
      }
      const delta = deltas[event.key]
      if (delta) move({x: camera.x + delta.x, y: camera.y + delta.y, zoom: camera.zoom})
      else if (event.key === "Home") move(home)
      else if (event.key === "+" || event.key === "=") zoomAt(1.25, home)
      else if (event.key === "-") zoomAt(0.8, home)
      else return
      event.preventDefault()
    }, options)

    island.mount()
    this.pauseMap = () => {
      connected = false
      island.pause()
    }
    this.resumeMap = () => {
      connected = true
      island.resume()
    }
    this.disposeMap = () => {
      listeners.abort()
      scope.revert()
      island.destroy()
    }
  },
  disconnected(this: MapHook) { this.pauseMap?.() },
  reconnected(this: MapHook) { this.resumeMap?.() },
  destroyed(this: MapHook) { this.disposeMap?.() },
}
