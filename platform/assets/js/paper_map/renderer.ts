import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"

import type {IslandRenderer} from "../canvas_island"
import {pageDevice} from "../value_cards/page_device"

export type PaperMapRenderer = IslandRenderer & {
  setView(x: number, y: number, zoom: number): void
  setFocus(point?: {x: number; y: number}): void
}

const mapWgsl = /* wgsl */ `
struct View {
  size: vec2f,
  offset: vec2f,
  zoom: f32,
  focus: vec2f,
  focused: f32,
}

@group(0) @binding(0) var<uniform> view: View;

fn halo(point: vec2f, center: vec2f, radius: vec2f) -> f32 {
  let distance = (point - center) / radius;
  return exp(-dot(distance, distance));
}

fn hairline(distance: f32, pixel: f32) -> f32 {
  return 1.0 - smoothstep(0.0, pixel * 1.3, distance);
}

@fragment fn fs_main(@builtin(position) position: vec4f) -> @location(0) vec4f {
  var color = vec3f(0.027, 0.051, 0.102);
  let unit = min(view.size.x, view.size.y) / 840.0;
  // The SVG uses a centered square viewBox with xMidYMid meet.
  let point = ((position.xy - view.size * 0.5) / unit - view.offset) / view.zoom;
  let pixel = 1.0 / (unit * view.zoom);
  let radius = length(point);

  color += vec3f(0.052, 0.056, 0.139) * halo(point, vec2f(156.0, -142.0), vec2f(285.0, 168.0));
  color += vec3f(0.012, 0.068, 0.076) * halo(point, vec2f(-165.0, 154.0), vec2f(247.0, 188.0));
  color += vec3f(0.025, 0.043, 0.085) * halo(point, vec2f(0.0), vec2f(105.0));

  color += view.focused * vec3f(0.065, 0.108, 0.168) *
    halo(point, view.focus, vec2f(65.0));

  let ring = abs(fract(radius / 72.0 + 0.5) - 0.5) * 72.0;
  let ring_weight = smoothstep(34.0, 70.0, radius) * (1.0 - smoothstep(349.0, 387.0, radius));
  let rings = hairline(ring, pixel) * ring_weight;

  let dot_center = (fract(point / 24.0 + 0.5) - 0.5) * 24.0;
  let dots = hairline(length(dot_center), pixel) * (1.0 - smoothstep(290.0, 498.0, radius));

  let angle = atan2(point.y, point.x);
  let tick_space = 0.2617994;
  let tangential = abs(fract(angle / tick_space + 0.5) - 0.5) * tick_space * radius;
  let ticks = hairline(tangential, pixel) * smoothstep(351.0, 355.0, radius) *
    (1.0 - smoothstep(360.0, 366.0, radius));

  color += vec3f(0.055, 0.087, 0.123) * (rings + 0.65 * ticks);
  color += vec3f(0.043, 0.067, 0.107) * dots;
  return vec4f(color, 1.0);
}
`

export async function loadPaperMapRenderer(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
): Promise<PaperMapRenderer> {
  const device = await pageDevice.join(onDeviceLost)
  const {gpu} = device
  let stage: ReturnType<typeof surface> | undefined
  let shader: ReturnType<typeof effect> | undefined
  let disposed = false

  const dispose = () => {
    if (disposed) return
    disposed = true
    shader?.dispose()
    stage?.dispose()
    pageDevice.leave(device, onDeviceLost)
  }

  try {
    const target = stage = surface(gpu, canvas, {
      autoResize: false,
      alphaMode: "opaque",
      label: "paper-map",
    })
    target.resize([size[0], size[1]])
    const pass = shader = effect(gpu, prepareShader(mapWgsl, "paper-map.wgsl"), {label: "paper-map.grid"})
    await pass.compile(target)

    let offset: [number, number] = [0, 0]
    let zoom = 1
    let focus: [number, number] = [0, 0]
    let focused = 0

    return {
      setView(x, y, scale) {
        offset = [x, y]
        zoom = scale
      },
      setFocus(point) {
        focused = Number(Boolean(point))
        if (point) focus = [point.x, point.y]
      },
      resize(width, height) {
        target.resize([width, height])
      },
      step() {
        return false
      },
      present() {
        const [width, height] = target.size
        pass.set({view: {size: [width, height], offset, zoom, focus, focused}})
        frame(gpu, current => current.pass(target, pass))
      },
      settled() {
        return gpu.settled()
      },
      dispose,
    }
  } catch (error) {
    dispose()
    throw error
  }
}
