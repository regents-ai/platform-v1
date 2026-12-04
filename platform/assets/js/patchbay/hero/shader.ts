// A narrow inspection light grazes the ray-traced housing as the page moves.
// The canvas is blended over the still. Neutral grey leaves its material intact.
export const patchbayHeroWgsl = /* wgsl */ `
struct Params {
  viewport: vec2f,
  travel: f32,
  presence: f32,
  point: vec2f,
}
@group(0) @binding(0) var<uniform> params: Params;

@fragment fn fs_main(@location(0) uv: vec2f) -> @location(0) vec4f {
  let aspect = params.viewport.x / max(1.0, params.viewport.y);
  let axis = (uv.x - 0.5) * 0.85 + (uv.y - 0.5) * 0.34;
  let travel = axis - mix(-0.52, 0.52, params.travel);
  let beam = exp(-travel * travel * 160.0);
  let shoulder = exp(-pow(abs(travel + 0.076) * 23.0, 2.0));
  let delta = (uv - params.point) * vec2f(aspect, 1.0);
  let spot = exp(-dot(delta, delta) * 10.0) * params.presence;
  let radius = (length(delta) - 0.17) * 45.0;
  let rim = exp(-radius * radius) * spot;
  let cool = vec3f(0.07, 0.14, 0.18) * (beam + rim * 0.5);
  let warm = vec3f(0.31, 0.22, 0.11) * (spot + shoulder * 0.28);
  return vec4f(clamp(vec3f(0.5) + cool + warm, vec3f(0.0), vec3f(1.0)), 1.0);
}
`
