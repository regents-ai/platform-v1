/**
 * Patchbay hero backdrop shader: smoked sapphire optical glass with curved
 * liquid-crystal refraction, confocal guilloché micro-filigree revealed inside
 * clearcoat speculars, and a calm central reading well so hero typography
 * maintains high contrast in both dark and light themes.
 */

export type PatchbayHeroPalette = {
  ground: string
  depth: string
  accent: string
  sheen: string
  isLight: boolean
}

export type PatchbayHeroFrame = {
  width: number
  height: number
  /** Device pixels per CSS pixel. */
  scale: number
  seconds: number
  /** Pointer across the hero (0..1, y down) and eased presence (0..1). */
  pointer: readonly [number, number, number]
  palette: PatchbayHeroPalette
}

/** Converts `#rrggbb` to linear-light RGBA channels for physically consistent mixing. */
export const hexToLinear = (hex: string, fallback: string): [number, number, number, number] => {
  const clean = /^#[0-9a-fA-F]{6}$/.test(hex) ? hex : fallback
  const channel = (at: number) => {
    const value = Number.parseInt(clean.slice(at, at + 2), 16) / 255
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4
  }
  return [channel(1), channel(3), channel(5), 1]
}

/** Complete uniform struct for `patchbay_hero.wgsl` (every member supplied with exact width). */
export const heroUniforms = (state: PatchbayHeroFrame) => ({
  params: {
    size: [state.width, state.height, state.scale, state.seconds],
    pointer: [state.pointer[0], state.pointer[1], state.pointer[2], state.palette.isLight ? 1 : 0],
    ground: hexToLinear(state.palette.ground, state.palette.isLight ? "#F1F4FB" : "#080C18"),
    depth: hexToLinear(state.palette.depth, state.palette.isLight ? "#DDE6F8" : "#132140"),
    accent: hexToLinear(state.palette.accent, state.palette.isLight ? "#2448B8" : "#7AA2FF"),
    sheen: hexToLinear(state.palette.sheen, state.palette.isLight ? "#FFFFFF" : "#D6EEFF"),
    quiet: [0.5, 0.48, 0.34, 0.46],
  },
})

export const patchbayHeroWgsl = /* wgsl */ `
struct Params {
  // width, height (device px), scale (device/CSS px), elapsed seconds
  size: vec4f,
  // pointer.xy (0..1, y down), pointer.z (eased presence), pointer.w (1.0 in light theme)
  pointer: vec4f,
  // Linear-light palette channels read from the stylesheet
  ground: vec4f,
  depth: vec4f,
  accent: vec4f,
  sheen: vec4f,
  // Calm reading envelope behind .phero__words: centre xy, desktop half-radii zw (0..1)
  quiet: vec4f,
}
@group(0) @binding(0) var<uniform> params: Params;

fn sat(v: f32) -> f32 {
  return clamp(v, 0.0, 1.0);
}

fn hash2(p: vec2f) -> f32 {
  let q = vec2u(vec2i(floor(p)));
  var n = (q.x * 1597334677u) ^ (q.y * 3812015801u);
  n = (n ^ (n >> 16u)) * 2246822519u;
  n = n ^ (n >> 13u);
  return f32(n >> 8u) / 16777216.0;
}

fn vnoise(p: vec2f) -> f32 {
  let i = floor(p);
  let f = fract(p);
  let u = f * f * (vec2f(3.0) - 2.0 * f);
  return mix(
    mix(hash2(i), hash2(i + vec2f(1.0, 0.0)), u.x),
    mix(hash2(i + vec2f(0.0, 1.0)), hash2(i + vec2f(1.0, 1.0)), u.x),
    u.y
  );
}

// Smooth 2-octave optical drift for liquid-crystal bends without foggy noise blotches.
fn smoothWarp(p: vec2f, t: f32) -> vec2f {
  let rot = mat2x2f(0.80, 0.60, -0.60, 0.80);
  let a = p * 0.62 + vec2f(t * 0.018, -t * 0.013);
  let b = rot * a * 1.78 + vec2f(5.3, 2.7);
  let wx = vnoise(a) * 0.68 + vnoise(b) * 0.32 - 0.5;
  let wy = vnoise(a + vec2f(9.1, 4.4)) * 0.68 + vnoise(b + vec2f(3.7, 8.2)) * 0.32 - 0.5;
  return vec2f(wx, wy);
}

// Sculptural folded sapphire heightfield: continuous curved glass swells for razor-sharp gloss.
fn glassHeight(p: vec2f, t: f32) -> f32 {
  let w = smoothWarp(p, t);
  let q = p + w * 0.34;

  // Sweeping diagonal optical ribbons that arch gently around the hero stage
  let ribbonA = sin(q.x * 2.15 + q.y * 1.55 + sin(q.y * 2.35 - t * 0.085) * 0.72);
  let ribbonB = cos(q.x * 1.48 - q.y * 2.28 + cos(q.x * 1.72 + t * 0.068) * 0.64);
  let arch = sin((q.x * q.x * 0.52 - q.y * q.y * 0.85) * 2.15 + t * 0.075);

  // Subtle twin-focal caustic lens swell
  let f1 = vec2f(-0.78 + 0.06 * sin(t * 0.11), -0.18 + 0.05 * cos(t * 0.09));
  let f2 = vec2f(0.78 + 0.06 * cos(t * 0.10), 0.18 + 0.05 * sin(t * 0.12));
  let lens = cos(length(q - f1) * 3.6 - t * 0.12) * cos(length(q - f2) * 3.4 + t * 0.10);

  return 0.44 * ribbonA + 0.30 * ribbonB + 0.16 * arch + 0.14 * lens;
}

fn toSrgb(c: vec3f) -> vec3f {
  let lo = c * 12.92;
  let hi = 1.055 * pow(max(c, vec3f(0.00001)), vec3f(1.0 / 2.4)) - vec3f(0.055);
  return select(hi, lo, c <= vec3f(0.0031308));
}

@fragment fn fs_main(@location(0) uv: vec2f) -> @location(0) vec4f {
  let res = max(params.size.xy, vec2f(1.0));
  let t = params.size.w;
  let isLight = params.pointer.w;
  let ratio = res.x / res.y;
  let asp = res / min(res.x, res.y);
  let p = (uv - vec2f(0.5)) * asp;

  // Aspect-aware superelliptical calm reading envelope cradling the full hero text column
  // (from eyebrow through CTA buttons) with an imperceptibly smooth feather into the wings.
  let wide = sat((ratio - 0.85) / 1.45);
  let rx = mix(0.46, params.quiet.z, wide);
  let ry = mix(0.42, params.quiet.w, wide);
  let rel = abs(uv - params.quiet.xy) / max(vec2f(rx, ry), vec2f(0.08));
  let wellDist = pow(pow(rel.x, 2.2) + pow(rel.y, 2.2), 1.0 / 2.2);
  let inWings = smoothstep(0.36, 1.42, wellDist);
  let flank = smoothstep(0.24, 1.48, wellDist);

  // Macro optical glass topography + smooth normal via central differences.
  let eps = 0.0045;
  let h0 = glassHeight(p, t);
  let hxP = glassHeight(p + vec2f(eps, 0.0), t);
  let hxM = glassHeight(p - vec2f(eps, 0.0), t);
  let hyP = glassHeight(p + vec2f(0.0, eps), t);
  let hyM = glassHeight(p - vec2f(0.0, eps), t);
  let grad = vec2f(hxP - hxM, hyP - hyM) / (2.0 * eps);

  // Precision lenticular micro-flutes embedded in the normal (band-limited via fwidth so
  // they break glossy reflections into fine sapphire ribs without ever shimmering).
  let flutePhase = (p.x * 11.5 - p.y * 6.8) + h0 * 2.15;
  let fluteFw = fwidth(flutePhase);
  let fluteFade = 1.0 / (1.0 + fluteFw * 4.5);
  let fluteDir = normalize(vec2f(11.5, -6.8) + grad * 2.15 + vec2f(0.0001));
  let fluteSlope = cos(flutePhase * 6.2831853) * fluteFade * 0.042 * inWings;

  let relief = mix(0.055, 0.24, flank);
  let nMacro = normalize(vec3f(-grad.x * relief, -grad.y * relief, 1.0));
  let n = normalize(vec3f(
    -grad.x * relief - fluteDir.x * fluteSlope,
    -grad.y * relief - fluteDir.y * fluteSlope,
    1.0
  ));

  // Gentle viewing parallax across the glass pane.
  let v = normalize(vec3f(-p.x * 0.20, -p.y * 0.20, 1.0));
  let ndv = max(dot(n, v), 0.001);
  let fresnel = pow(1.0 - ndv, 3.6);

  // Studio clearcoat lighting: crisp grazing strips sweeping slowly across the curved crystal.
  let l1Pos = vec3f(-0.92 + 0.32 * sin(t * 0.11), -0.68 + 0.14 * cos(t * 0.08), 1.05);
  let l1 = normalize(l1Pos - vec3f(p, 0.0));
  let h1 = normalize(l1 + v);
  let ndh1 = max(dot(n, h1), 0.0);
  let ndh1Macro = max(dot(nMacro, h1), 0.0);
  let sheen1 = pow(ndh1Macro, 14.0);
  let clearcoat1 = pow(ndh1, 96.0);
  let razor1 = pow(ndh1, 280.0);

  let l2Pos = vec3f(1.05 + 0.28 * cos(t * 0.09), 0.62 + 0.16 * sin(t * 0.10), 0.92);
  let l2 = normalize(l2Pos - vec3f(p, 0.0));
  let h2 = normalize(l2 + v);
  let ndh2 = max(dot(n, h2), 0.0);
  let sheen2 = pow(ndh2, 22.0);
  let clearcoat2 = pow(ndh2, 130.0);

  // Subtle pointer-steered glossy studio reflection (eased cleanly on hover).
  let ptrP = (params.pointer.xy - vec2f(0.5)) * asp;
  let lp = normalize(vec3f(ptrP - p, 0.48));
  let hp = normalize(lp + v);
  let ptrDist = length(p - ptrP);
  let ptrFalloff = exp(-ptrDist * ptrDist * 3.8) * params.pointer.z;
  let ndhp = max(dot(n, hp), 0.0);
  let specPtr = (pow(ndhp, 72.0) * 0.85 + pow(ndhp, 18.0) * 0.20) * ptrFalloff;

  // Confocal optical guilloché (orthogonal elliptic + hyperbolic interference arcs).
  // Foci sit outside the visible frame so every arc sweeps cleanly edge-to-edge with no
  // interior focus singularities; unconditional fwidth() keeps every hairline crisp.
  let focusSpan = asp.x * 0.5 + mix(0.34, 0.42, wide);
  let c1 = vec2f(-focusSpan, -0.10 + 0.05 * sin(t * 0.09));
  let c2 = vec2f(focusSpan, 0.10 - 0.05 * cos(t * 0.08));
  let d1 = length(p - c1);
  let d2 = length(p - c2);

  let ellipPhase = (d1 + d2) * 7.6 + h0 * 1.15 - t * 0.06;
  let fwEllip = fwidth(ellipPhase);
  let arcEllip = 1.0 - smoothstep(0.0, fwEllip * 1.35 + 0.012, abs(fract(ellipPhase + 0.5) - 0.5));

  let hyperPhase = (d1 - d2) * 8.4 + h0 * 1.05 + t * 0.04;
  let fwHyper = fwidth(hyperPhase);
  let arcHyper = 1.0 - smoothstep(0.0, fwHyper * 1.35 + 0.012, abs(fract(hyperPhase + 0.5) - 0.5));

  // Secondary finer harmonic nestled between primary optical arcs.
  let subEllip = 1.0 - smoothstep(
    0.0,
    fwEllip * 2.2 + 0.018,
    abs(fract(ellipPhase * 2.0 + 0.5) - 0.5)
  );

  // Jewel-like micro-glints where the orthogonal arcs cross inside a glossy highlight.
  let crossings = arcEllip * arcHyper;

  // Fine fluted sheen lines aligned with the optical glass ridges.
  let fluteCrest = 1.0 - smoothstep(
    0.0,
    fluteFw * 1.5 + 0.015,
    abs(fract(flutePhase + 0.5) - 0.5)
  );

  // Cool anti-reflective optical lens dispersion (strictly cobalt -> periwinkle -> glacial ice).
  let disp = sat(0.5 + 0.5 * cos(fresnel * 4.2 + h0 * 1.65 + (d1 - d2) * 0.7));
  let coatTint = mix(params.accent.rgb, params.sheen.rgb, sat(0.32 + 0.56 * disp + 0.25 * fresnel));
  let iceHighlight = mix(params.sheen.rgb, vec3f(0.86, 0.95, 1.0), 0.45);

  // Combined glossy irradiance driving which intricate micro-details catch light.
  let glintField = sat(sheen1 * 1.45 + sheen2 * 1.25 + clearcoat1 * 2.2 + clearcoat2 * 1.8 + ptrFalloff * 1.4);

  // Velvet sapphire base body: serene obsidian calm behind text, deep dimensional fold outward.
  let foldShade = sat(0.5 + 0.42 * h0 + 0.24 * dot(nMacro, l1));
  let depthWeight = sat(0.08 + foldShade * (0.14 + 0.74 * flank));
  var col = mix(params.ground.rgb, params.depth.rgb, depthWeight);

  // Strict readability gating: text column stays quiet; outer wings carry rich gloss & intricacy.
  let wingGate = mix(0.035, 1.0, inWings);
  let glossGate = mix(0.045, 1.0, inWings);
  let arcEnergy = (arcEllip * 0.56 + arcHyper * 0.48 + subEllip * 0.14) * wingGate;
  let fluteEnergy = fluteCrest * fluteFade * wingGate;

  if (isLight < 0.5) {
    // Deep smoked sapphire refraction under the outer glass swells
    col = col + params.accent.rgb * (0.052 * sheen1 + 0.046 * sheen2 + 0.048 * fresnel) * glossGate;

    // Intricate confocal guilloché & micro-flutes emerge delicately where studio light grazes
    let etchReveal = 0.16 + 0.84 * glintField;
    col = col + coatTint * arcEnergy * 0.115 * etchReveal;
    col = col + params.sheen.rgb * crossings * wingGate * (0.07 + 0.30 * glintField);
    col = col + coatTint * fluteEnergy * (0.02 + 0.08 * sat(clearcoat1 * 2.6 + clearcoat2 * 2.4 + sheen1 + sheen2));

    // Crisp multi-lobe glossy clearcoat reflections (satin -> clearcoat -> razor ice crest)
    let satinGloss = (sheen1 * 0.088 + sheen2 * 0.082) * glossGate;
    let mirrorGloss = (clearcoat1 * 0.34 + clearcoat2 * 0.30) * glossGate;
    let razorGloss = (razor1 * 0.44 + pow(ndh2, 260.0) * 0.34) * glossGate;
    col = col + mix(params.accent.rgb, params.sheen.rgb, 0.58) * satinGloss;
    col = col + coatTint * mirrorGloss;
    col = col + iceHighlight * razorGloss;

    // Pointer-steered optical glint (gentle inside text zone, brighter on glass wings)
    col = col + iceHighlight * specPtr * mix(0.05, 0.28, inWings);

    // Architectural glass bevel catchlight along the top rim
    let topEdge = exp(-uv.y * 42.0) * (0.22 + 0.78 * (1.0 - abs(uv.x - 0.5) * 1.45));
    col = col + iceHighlight * sat(topEdge) * 0.12;

    // Soft smoked-glass framing depth at extreme corners
    let frameVig = smoothstep(0.75, 1.65, length((uv - vec2f(0.5)) * vec2f(1.08, 1.28)));
    col = mix(col, params.ground.rgb * 0.70, frameVig * 0.34);
  } else {
    // Light mode: polished cool porcelain sapphire glass with crisp sapphire micro-etch & pure white clearcoat
    let etchReveal = 0.28 + 0.72 * glintField;
    col = mix(col, params.accent.rgb, sat(arcEnergy * 0.17 * etchReveal));
    col = mix(col, params.accent.rgb, sat(crossings * wingGate * (0.14 + 0.30 * glintField)));
    col = mix(col, params.accent.rgb, sat(fluteEnergy * (0.03 + 0.07 * sat(sheen1 + sheen2))));

    // Subtle cool sapphire shadow depth in outer wave troughs so white speculars pop
    let trough = sat(0.5 - 0.5 * h0) * inWings;
    col = mix(col, params.depth.rgb, trough * 0.54);

    // Glossy white studio clearcoat highlights across the porcelain-sapphire wings
    let lightGloss = sat((sheen1 * 0.26 + clearcoat1 * 0.60 + razor1 * 0.68 + sheen2 * 0.20 + clearcoat2 * 0.44) * glossGate);
    col = mix(col, params.sheen.rgb, lightGloss);
    col = mix(col, params.sheen.rgb, sat(specPtr * mix(0.08, 0.35, inWings)));

    let topEdge = exp(-uv.y * 36.0) * 0.36;
    col = mix(col, params.sheen.rgb, sat(topEdge));
  }

  // 1-LSB micro-dither eliminates 8-bit gradient banding on dark obsidian sapphire tones.
  let dither = (hash2(uv * res + vec2f(fract(t) * 113.0, 17.0)) - 0.5) / 255.0;
  let srgb = toSrgb(clamp(col, vec3f(0.0), vec3f(1.0))) + vec3f(dither);
  return vec4f(clamp(srgb, vec3f(0.0), vec3f(1.0)), 1.0);
}
`
