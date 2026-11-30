import type {Hook} from "../hook_composition"

type Spec = {
  root: string
  tla: string
  config: string
  valid: string
  bug: string
}
type Step = {action: {name: string} | null; state: string[]}
type Model = {vars: {name: string}[]}
type Check = {
  status: string; name?: string; message?: string; distinct: number; depth: number; trace?: Step[]
}
type Conformance = {
  status: string; name?: string; message?: string; line?: number; matched: number; observations: number
  ignored: number
  failed?: {observation: unknown}
  nearest?: {action: string | null; differs: {var: string; observed: unknown; expected: unknown}[]}[]
}
type Reply = {ready: true} | {error: string} | {result: Check; model: Model} | {result: Conformance}
type PlaygroundHook = {el: HTMLElement}

function node<K extends keyof HTMLElementTagNameMap>(tag: K, text?: string): HTMLElementTagNameMap[K] {
  const element = document.createElement(tag)
  if (text !== undefined) element.textContent = text
  return element
}

function drawTrace(details: HTMLElement, steps: Step[], model: Model) {
  const list = node("ol")
  list.className = "sv-steps"
  for (const [index, step] of steps.entries()) {
    const item = node("li")
    item.append(node("strong", `${index + 1}. ${step.action?.name ?? "Initial state"}`))
    const previous = steps[index - 1]?.state
    for (const [position, value] of step.state.entries()) {
      if (previous?.[position] === value) continue
      const change = node("code", `${model.vars[position].name}  `)
      if (previous) {
        const before = node("span", previous[position])
        before.className = "sv-before"
        change.append(before, " → ")
      }
      const after = node("span", value)
      after.className = "sv-after"
      change.append(after)
      item.append(change)
    }
    list.append(item)
  }
  details.append(node("h4", "Counterexample trace"), list)
}

function metric(container: HTMLElement, label: string, value: string) {
  const group = node("div")
  const reading = node("dd", value)
  group.append(node("dt", label), reading)
  container.append(group)
  return reading
}

function mount(root: HTMLElement) {
  const find = <T extends HTMLElement>(selector: string) => root.querySelector<T>(selector)!
  const specs = JSON.parse(root.dataset.specs!) as Spec[]
  const select = find<HTMLSelectElement>("#sv-spec")
  const jsonl = find<HTMLTextAreaElement>("#sv-jsonl")
  const tabs = Array.from(root.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
  const runButtons = root.querySelectorAll<HTMLButtonElement>("[data-run]")
  const status = find("#sv-status")
  const details = find("#sv-details")
  const metrics = find(".sv-metrics")
  const subscriptions = new AbortController()
  const options = {signal: subscriptions.signal}
  const drafts = new Map<string, string>()
  let spec = specs[select.selectedIndex]
  let selectedTab = 0
  let ready = false
  let inputsVersion = 0
  let pending: {version: number; start: number; elapsed: HTMLElement} | undefined
  let timer: number | undefined
  let worker: Worker | undefined

  function say(message: string, tone?: "good" | "bad") {
    status.textContent = message
    if (tone) status.dataset.tone = tone
    else delete status.dataset.tone
  }

  function clearOutput() {
    inputsVersion++
    metrics.replaceChildren()
    details.replaceChildren()
    if (ready) say(pending ? "Inputs changed. Finishing the previous run…" : "Ready to run")
  }

  function showSpec() {
    for (const group of root.querySelectorAll<HTMLElement>("[data-guards]")) {
      group.hidden = group.dataset.guards !== spec.root
    }
    find("[data-source]").textContent = spec.tla
    jsonl.value = drafts.get(spec.root) ?? spec.valid
    clearOutput()
  }

  function showTab(index: number) {
    if (index === selectedTab) return
    selectedTab = index
    tabs.forEach((tab, i) => {
      const selected = index === i
      tab.setAttribute("aria-selected", String(selected))
      tab.tabIndex = selected ? 0 : -1
      find(`#${tab.getAttribute("aria-controls")}`).hidden = !selected
    })
    clearOutput()
  }

  for (const [i, tab] of tabs.entries()) {
    tab.addEventListener("click", () => showTab(i), options)
    tab.addEventListener("keydown", event => {
      const destination = {
        ArrowRight: (i + 1) % tabs.length,
        ArrowLeft: (i + tabs.length - 1) % tabs.length,
        Home: 0,
        End: tabs.length - 1,
      }[event.key]
      if (destination === undefined) return
      event.preventDefault()
      showTab(destination)
      tabs[destination].focus()
    }, options)
  }
  select.addEventListener("change", () => {
    spec = specs[select.selectedIndex]
    showSpec()
  }, options)
  root.querySelectorAll("input[type=checkbox]").forEach(input => input.addEventListener("change", clearOutput, options))
  jsonl.addEventListener("input", () => {
    drafts.set(spec.root, jsonl.value)
    clearOutput()
  }, options)
  for (const button of root.querySelectorAll<HTMLButtonElement>("[data-preset]")) {
    button.addEventListener("click", () => {
      jsonl.value = button.dataset.preset === "bug" ? spec.bug : spec.valid
      drafts.set(spec.root, jsonl.value)
      clearOutput()
      jsonl.focus()
    }, options)
  }

  function updateElapsed() {
    if (pending) pending.elapsed.textContent = `${Math.round(performance.now() - pending.start).toLocaleString()} ms`
  }

  function finish() {
    updateElapsed()
    window.clearInterval(timer)
    pending = undefined
    for (const button of runButtons) button.disabled = !ready
  }

  function run() {
    if (!worker || !ready || pending) return
    clearOutput()
    // CFG constants retain their place in the canonical config alongside all its bounds and invariants.
    let config = spec.config
    for (const guard of root.querySelectorAll<HTMLInputElement>("[data-guards]:not([hidden]) input")) {
      const assignment = new RegExp(`(\\b${guard.value}\\s*=\\s*)(?:TRUE|FALSE)\\b`)
      config = config.replace(assignment, `$1${guard.checked ? "TRUE" : "FALSE"}`)
    }
    say(selectedTab === 0 ? "Exploring states…" : "Checking trace…")
    pending = {version: inputsVersion, start: performance.now(), elapsed: metric(metrics, "Elapsed", "0 ms")}
    for (const button of runButtons) button.disabled = true
    timer = window.setInterval(updateElapsed, 100)
    const input = {root: spec.root, tla: spec.tla, config}
    worker.postMessage(selectedTab === 0 ? input : {...input, trace: jsonl.value})
  }

  function renderCheck(result: Check, model: Model) {
    metric(metrics, "Distinct states", result.distinct.toLocaleString())
    metric(metrics, "Search depth", String(result.depth))
    if (result.status === "ok") say("SAFE (0 violations)", "good")
    else if (result.status.startsWith("invariant")) say(`INVARIANT BROKEN: ${result.name}`, "bad")
    else say([result.status, result.name].filter(Boolean).join(" · "), "bad")
    if (result.message) details.append(node("p", result.message))
    if (result.trace?.length) drawTrace(details, result.trace, model)
  }

  function renderConformance(result: Conformance) {
    const where = result.line === undefined ? "" : `line ${result.line}: `
    if (result.status === "conforms") say("CONFORMS", "good")
    else say(`${where}${result.status}${result.name ? " · " + result.name : ""}`, "bad")
    metric(metrics, "Matched observations", `${result.matched} / ${result.observations}`)
    if (result.ignored) metric(metrics, "Ignored entries", String(result.ignored))
    if (result.message) details.append(node("p", result.message))
    if (result.failed) details.append(node("code", JSON.stringify(result.failed.observation)))
    for (const step of result.nearest ?? []) {
      for (const diff of step.differs) {
        const line = node("p")
        line.append(node("code", `${step.action ?? "Step"} · ${diff.var}`),
          ` expected ${JSON.stringify(diff.expected)}, observed ${JSON.stringify(diff.observed)}`)
        details.append(line)
      }
    }
  }

  showSpec()
  say("Loading Everystate…")
  for (const button of runButtons) button.addEventListener("click", run, options)
  try {
    worker = new Worker("/assets/wasm/everystate_worker.mjs", {type: "module", name: "Swarm Verify"})
    worker.onmessage = ({data}: MessageEvent<Reply>) => {
      if ("ready" in data) {
        ready = true
        finish()
        say("Ready to run")
        return
      }
      const stale = pending !== undefined && pending.version !== inputsVersion
      finish()
      if (stale) {
        say("Ready to run")
        return
      }
      if ("error" in data) say(data.error, "bad")
      else if ("model" in data) renderCheck(data.result, data.model)
      else renderConformance(data.result)
    }
    worker.onerror = () => {
      ready = false
      finish()
      say("The Everystate worker stopped. Reload the page to try again.", "bad")
    }
  } catch {
    say("Everystate needs a browser with WebAssembly and module worker support.", "bad")
  }

  return () => {
    subscriptions.abort()
    worker?.terminate()
    window.clearInterval(timer)
  }
}

// The static HTTP render is interactive even when the LiveView socket cannot connect.
// A subsequent socket mount adopts that worker and its unsaved edits.
let active: {root: HTMLElement; dispose: () => void} | undefined

function attach(root: HTMLElement) {
  if (active?.root === root) return
  active?.dispose()
  active = {root, dispose: mount(root)}
}

export function mountSwarmVerifyPage() {
  const root = document.getElementById("swarm-verify-playground")
  if (root) attach(root)
}

export const SwarmVerifyPlayground: Hook = {
  mounted(this: PlaygroundHook) { attach(this.el) },
  destroyed(this: PlaygroundHook) {
    if (active?.root === this.el) {
      active.dispose()
      active = undefined
    }
  },
}
