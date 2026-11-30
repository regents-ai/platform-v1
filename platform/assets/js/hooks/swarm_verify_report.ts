export type Step = {action: {name: string} | null; state: string[]}
export type Model = {vars: {name: string}[]}
export type Check = {
  status: string; name?: string; message?: string; distinct: number; depth: number; trace?: Step[]
}

export function computeStepDiffs(steps: Step[], model: Model) {
  return steps.map((step, index) => {
    const previous = steps[index - 1]?.state
    const changed: {name: string; before: string | null; after: string}[] = []
    const unchanged: {name: string; value: string}[] = []
    model.vars.forEach(({name}, position) => {
      const value = step.state[position]
      if (previous && previous[position] === value) unchanged.push({name, value})
      else changed.push({name, before: previous?.[position] ?? null, after: value})
    })
    return {changed, unchanged}
  })
}

// Keep token offsets into the editor so changing a guard preserves the user's formatting.
function configTokens(config: string) {
  const lexer = /\\\*[^\r\n]*|"(?:\\.|[^"\\])*"|\(\*|\w+|\S/g
  const delimiters = /\(\*|\*\)/g
  const tokens: RegExpExecArray[] = []
  let token
  while ((token = lexer.exec(config))) {
    if (token[0].startsWith("\\*")) continue
    if (token[0] !== "(*") {
      tokens.push(token)
      continue
    }
    // TLA+ block comments may nest. Only comment delimiters have meaning inside them.
    let depth = 1
    delimiters.lastIndex = lexer.lastIndex
    while (depth > 0) {
      const delimiter = delimiters.exec(config)
      if (!delimiter) return tokens
      depth += delimiter[0] === "(*" ? 1 : -1
    }
    lexer.lastIndex = delimiters.lastIndex
  }
  return tokens
}

const directives = new Set([
  "SPECIFICATION", "INIT", "NEXT", "CONSTANT", "CONSTANTS", "CONSTRAINT", "CONSTRAINTS",
  "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS", "INVARIANT", "INVARIANTS", "PROPERTY", "PROPERTIES",
  "SYMMETRY", "VIEW", "CHECK_DEADLOCK", "ALIAS", "POSTCONDITION", "RL_REWARD",
])

export function extractInvariants(config: string): string[] {
  const names = new Set<string>()
  let reading = false
  for (const [token] of configTokens(config)) {
    if (directives.has(token)) reading = token === "INVARIANT" || token === "INVARIANTS"
    else if (reading && /^\w+$/.test(token)) names.add(token)
  }
  return [...names]
}

export function guardAssignment(config: string, name: string) {
  const tokens = configTokens(config)
  let constants = false
  let assignment: {offset: number; value: string} | undefined
  for (const [i, [token]] of tokens.entries()) {
    if (directives.has(token)) constants = token === "CONSTANTS" || token === "CONSTANT"
    if (!constants || token !== name || tokens[i + 1]?.[0] !== "=") continue
    const value = tokens[i + 2]
    if (assignment || !value || !["TRUE", "FALSE"].includes(value[0])) return undefined
    assignment = {offset: value.index, value: value[0]}
  }
  return assignment
}

export async function sha256Prefixed(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))
  return "sha256:" + Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("")
}

const schemaVersion = "techtree.post-math.v1alpha1"
const version = "0.4.4"

type Json = string | number | boolean | null | Json[] | {[key: string]: Json}

// The registry hashes the RFC 8785 encoding of the body, excluding operational metadata.
function canonicalText(value: Json): string {
  if (Array.isArray(value)) return "[" + value.map(canonicalText).join(",") + "]"
  if (value === null || typeof value !== "object") return JSON.stringify(value)
  const fields = Object.keys(value).sort().map(key => JSON.stringify(key) + ":" + canonicalText(value[key]))
  return "{" + fields.join(",") + "}"
}

async function proofObject<T extends Record<string, Json>>(kind: string, spec: T) {
  const body = {schema_version: schemaVersion, kind, spec}
  return {...body, digest: await sha256Prefixed(canonicalText(body)), operational: {}}
}

export async function buildProofDraft(input: {
  root: string; tla: string; config: string; check: Check; traces: ReadonlyMap<string, boolean>
}) {
  const {root, tla, config, check, traces} = input
  const invariants = extractInvariants(config)
  if (!invariants.length) throw new Error("Add an INVARIANT to the configuration to export a registry draft.")
  const [specHash, configHash, traceChecks] = await Promise.all([
    sha256Prefixed(tla), sha256Prefixed(config),
    Promise.all([...traces].map(async ([text, conforms]) => {
      const digest = await sha256Prefixed(text)
      return {trace: `${root}-${digest.slice(7, 19)}.jsonl`, trace_sha256: digest, conforms}
    })),
  ])
  const artifact = (role: string, digest: string) => proofObject("VerificationArtifact", {
    role, content_digest: digest, uri: `urn:${digest}`,
  })
  const [toolchain, ...artifacts] = await Promise.all([
    proofObject("ToolchainPin", {ecosystem: "everystate", version}),
    artifact("tla_spec", specHash), artifact("model_config", configHash),
  ])
  const status = check.status.startsWith("invariant") ? "invariant"
    : check.status === "ok" || check.status === "deadlock" ? check.status : "error"
  const broken = status === "invariant" ? check.name ?? null : null
  const pass = status === "ok" && check.distinct > 0 && traceChecks.every(trace => trace.conforms)
  const report = await proofObject("StateMachineConformanceReport", {
    prover: "everystate", everystate_version: version, spec_module: root,
    spec_sha256: specHash, config_sha256: configHash, model_status: status,
    distinct_states: check.distinct, max_depth: check.depth, invariants_checked: invariants,
    broken_invariant: broken, planted_bug_checks: [], trace_conformance: traceChecks,
    verdict: pass ? "pass" : status === "error" ? "warn" : "fail",
    toolchain_pin: toolchain.digest, evidence_artifacts: artifacts.map(item => item.digest),
    limitations: ["Bounded by the supplied model and configuration. Trace checks cover only the supplied observations."],
    attestation: "participant",
  })
  return {
    ...report,
    operational: {
      note: "Unsigned browser draft. Bundle the report with its supporting objects, sign it, and submit to /techtree/formal.",
      supporting_objects: [toolchain, ...artifacts],
    },
  }
}
