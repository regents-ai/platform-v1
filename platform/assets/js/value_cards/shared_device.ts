/**
 * Re-exports the shared page-wide WebGPU device pool from `regent_ui` so every
 * island on the page (holographic cards, value cards, theme switch, heroes, charts)
 * draws on a single shared `GPUDevice`.
 */
export {
  pageDevice,
  shareDevice,
  type Shareable,
  type Shared,
  type SharedDevicePool,
} from "../../vendor/regent_ui/vgpu_device.mjs"
