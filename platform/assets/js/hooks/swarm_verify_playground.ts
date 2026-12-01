import type {Hook} from "../hook_composition"
import {buildProofDraft, computeStepDiffs, guardAssignment} from "./swarm_verify_report"
import type {Check, Model, Step} from "./swarm_verify_report"

type Spec = {
  root: string
  tla: string
  config: string
  valid: string
  bug: string
}
type Conformance = {
  status: string; name?: string; message?: string; line?: number; matched: number; observations: number
  ignored: number
  failed?: {observation: unknown}
  nearest?: {action: string | null; differs: {var: string; observed: unknown; expected: unknown}[]}[]
}
type Reply = {ready: true} | {error: string} | {result: Check; model: Model} | {result: Conformance; check?: Check}
type PlaygroundHook = {el: HTMLElement}
type Draft = {tla: string; config: string; trace: string; check?: Check; traces: Map<string, boolean>}

function node<K extends keyof HTMLElementTagNameMap>(tag: K, text?: string): HTMLElementTagNameMap[K] {
  const element = document.createElement(tag)
  if (text !== undefined) element.textContent = text
  return element
}

function drawTrace(details: HTMLElement, steps: Step[], model: Model, violation?: string) {
  const diffs = computeStepDiffs(steps, model)
  const controls = node("fieldset")
  controls.className = "sv-trace-controls"
  controls.setAttribute("aria-label", "Counterexample state view")
  const list = node("ol")
  list.className = "sv-steps"

  function render(fullState: boolean) {
    list.replaceChildren()
    steps.forEach((step, index) => {
      const item = node("li")
      item.append(node("strong", `${index + 1}. ${step.action?.name ?? "Initial state"}`))
      if (violation && index === steps.length - 1) {
        const badge = node("span", `Invariant violated · ${violation}`)
        badge.className = "sv-violation"
        item.className = "sv-violating-step"
        item.append(badge)
      }
      if (fullState) {
        model.vars.forEach(({name}, pos) => item.append(node("code", `${name} = ${step.state[pos]}`)))
      } else {
        for (const {name, before, after} of diffs[index].changed) {
          const line = node("code", `${name}  `)
          if (before !== null) {
            const old = node("span", before)
            old.className = "sv-before"
            line.append(old, " → ")
          }
          line.append(after)
          item.append(line)
        }
        if (!diffs[index].changed.length) item.append(node("small", "No variable changed"))
      }
      list.append(item)
    })
  }

  for (const [value, text] of [["changes", "Changed vars only"], ["full-state", "Show full state"]]) {
    const label = node("label")
    const radio = node("input")
    radio.type = "radio"
    radio.name = "sv-state-view"
    radio.value = value
    radio.checked = value === "changes"
    radio.addEventListener("change", () => render(value === "full-state"))
    label.append(radio, text)
    controls.append(label)
  }
  render(false)
  details.append(node("h4", "Counterexample trace"), controls, list)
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
  const tla = find<HTMLTextAreaElement>("#sv-tla")
  const cfg = find<HTMLTextAreaElement>("#sv-cfg")
  const reset = find<HTMLButtonElement>("#sv-reset")
  const proof = find("#sv-proof")
  const exportStatus = find("#sv-export-status")
  const cliStatus = find("#sv-cli-status")
  const jsonl = find<HTMLTextAreaElement>("#sv-jsonl")
  const tabs = Array.from(root.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
  const runButtons = root.querySelectorAll<HTMLButtonElement>("[data-run]")
  const status = find("#sv-status")
  const details = find("#sv-details")
  const metrics = find(".sv-metrics")
  const subscriptions = new AbortController()
  const options = {signal: subscriptions.signal}
  const drafts = specs.map<Draft>(spec => ({
    tla: spec.tla, config: spec.config, trace: spec.valid,
    traces: new Map(),
  }))
  let draft = drafts[select.selectedIndex]
  let exported: string | undefined
  let editTimer: number | undefined
  let runWhenReady = false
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
    window.clearTimeout(editTimer)
    runWhenReady = false
    if (pending) {
      worker?.terminate()
      ready = false
      finish()
      startWorker()
    }
    exported = undefined
    proof.hidden = true
    exportStatus.textContent = ""
    cliStatus.textContent = ""
    metrics.replaceChildren()
    details.replaceChildren()
    if (ready) say("Ready to run")
  }

  function syncEditors() {
    const edited = tla.value !== spec.tla || cfg.value !== spec.config
    reset.disabled = !edited
    const editStatus = edited ? "Custom edits" : "Canonical source"
    const indicator = find("#sv-edit-status")
    if (indicator.textContent !== editStatus) indicator.textContent = editStatus
    for (const guard of root.querySelectorAll<HTMLInputElement>("[data-guards]:not([hidden]) input")) {
      const assignment = guardAssignment(cfg.value, guard.value)
      guard.checked = assignment?.value === "TRUE"
      guard.indeterminate = !assignment
      guard.disabled = !assignment
      guard.title = assignment ? "" : "Set this guard to TRUE or FALSE in the configuration."
    }
  }

  function sourceChanged() {
    clearOutput()
    draft.tla = tla.value
    draft.config = cfg.value
    draft.check = undefined
    draft.traces.clear()
    syncEditors()
    editTimer = window.setTimeout(() => {
      if (ready) run()
      else runWhenReady = true
    }, 300)
  }

  function showSpec() {
    for (const command of root.querySelectorAll<HTMLElement>("[data-cli-for]")) {
      command.hidden = command.dataset.cliFor !== spec.root
    }
    for (const group of root.querySelectorAll<HTMLElement>("[data-guards]")) {
      group.hidden = group.dataset.guards !== spec.root
    }
    draft = drafts[select.selectedIndex]
    tla.value = draft.tla
    cfg.value = draft.config
    jsonl.value = draft.trace
    syncEditors()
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
  tla.addEventListener("input", sourceChanged, options)
  cfg.addEventListener("input", sourceChanged, options)
  reset.addEventListener("click", () => {
    tla.value = spec.tla
    cfg.value = spec.config
    sourceChanged()
    tla.focus()
  }, options)
  for (const guard of root.querySelectorAll<HTMLInputElement>("[data-guards] input")) {
    guard.addEventListener("change", () => {
      const match = guardAssignment(cfg.value, guard.value)
      if (!match) return
      cfg.setRangeText(guard.checked ? "TRUE" : "FALSE", match.offset, match.offset + match.value.length, "preserve")
      sourceChanged()
    }, options)
  }
  jsonl.addEventListener("input", () => {
    draft.trace = jsonl.value
    clearOutput()
  }, options)
  for (const button of root.querySelectorAll<HTMLButtonElement>("[data-preset]")) {
    button.addEventListener("click", () => {
      jsonl.value = button.dataset.preset === "bug" ? spec.bug : spec.valid
      draft.trace = jsonl.value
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
    const modelCheck = selectedTab === 0
    say(modelCheck ? "Exploring states…" : draft.check ? "Checking trace…" : "Checking trace and model…")
    pending = {version: inputsVersion, start: performance.now(), elapsed: metric(metrics, "Elapsed", "0 ms")}
    for (const button of runButtons) button.disabled = true
    timer = window.setInterval(updateElapsed, 100)
    const input = {root: spec.root, tla: draft.tla, config: draft.config}
    worker.postMessage(modelCheck ? input : {...input, trace: jsonl.value, includeCheck: !draft.check})
  }

  function renderCheck(result: Check, model: Model) {
    metric(metrics, "Distinct states", result.distinct.toLocaleString())
    metric(metrics, "Search depth", String(result.depth))
    if (result.status === "ok") say("SAFE (0 violations)", "good")
    else if (result.status.startsWith("invariant")) say(`INVARIANT BROKEN: ${result.name}`, "bad")
    else say([result.status, result.name].filter(Boolean).join(" · "), "bad")
    if (result.message) details.append(node("p", result.message))
    if (result.trace?.length) drawTrace(details, result.trace, model, result.status.startsWith("invariant") ? result.name : undefined)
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

  async function showProof(version: number) {
    const check = draft.check
    if (!check) return
    try {
      const report = await buildProofDraft({root: spec.root, ...draft, check})
      if (version !== inputsVersion) return
      for (const [selector, hash] of [["tla", report.spec.spec_sha256], ["cfg", report.spec.config_sha256]]) {
        const code = find(`[data-hash="${selector}"]`)
        code.textContent = hash
        code.title = hash
      }
      exported = JSON.stringify(report, null, 2)
      const count = report.spec.trace_conformance.length
      find("#sv-verdict").textContent = `Unsigned · ${report.spec.verdict} · ${count} ${count === 1 ? "trace" : "traces"}`
      proof.hidden = false
    } catch (error) {
      if (version === inputsVersion) {
        details.append(node("p", error instanceof Error ? `Proof draft unavailable. ${error.message}` : "Proof draft unavailable."))
      }
    }
  }

  find("#sv-copy").addEventListener("click", async () => {
    if (!exported) return
    const version = inputsVersion
    try {
      await navigator.clipboard.writeText(exported)
      if (version === inputsVersion) exportStatus.textContent = "JSON copied."
    } catch {
      if (version === inputsVersion) exportStatus.textContent = "Clipboard unavailable. Use Download .json."
    }
  }, options)
  find("#sv-download").addEventListener("click", () => {
    if (!exported) return
    const url = URL.createObjectURL(new Blob([exported], {type: "application/json"}))
    const link = node("a")
    link.href = url
    link.download = `${spec.root}-everystate-draft.json`
    link.click()
    window.setTimeout(() => URL.revokeObjectURL(url), 0)
    exportStatus.textContent = "Download started."
  }, options)

  find("#sv-copy-cli").addEventListener("click", async () => {
    const version = inputsVersion
    const command = root.querySelector<HTMLElement>("[data-cli-for]:not([hidden])")?.textContent?.trim()
    if (!command) return
    try {
      await navigator.clipboard.writeText(command)
      if (version === inputsVersion) cliStatus.textContent = "Command copied."
    } catch {
      if (version === inputsVersion) cliStatus.textContent = "Clipboard unavailable. Select the command to copy it."
    }
  }, options)

  function startWorker() {
    say("Loading Everystate…")
    try {
      const current = new Worker("/assets/wasm/everystate_worker.mjs?v=0.4.4-2", {type: "module", name: "Swarm Verify"})
      worker = current
      current.onmessage = ({data}: MessageEvent<Reply>) => {
        if (worker !== current) return
        if ("ready" in data) {
          ready = true
          finish()
          say("Ready to run")
          if (runWhenReady) run()
          return
        }
        const version = pending?.version
        finish()
        if ("error" in data) say(data.error, "bad")
        else if (version !== undefined && version === inputsVersion) {
          if ("model" in data) {
            draft.check = data.result
            renderCheck(data.result, data.model)
            void showProof(version)
          } else {
            if (data.check) draft.check = data.check
            renderConformance(data.result)
            draft.traces.set(draft.trace, data.result.status === "conforms")
            void showProof(version)
          }
        }
      }
      current.onerror = () => {
        if (worker !== current) return
        ready = false
        finish()
        say("The Everystate worker stopped. Reload the page to try again.", "bad")
      }
    } catch {
      say("Everystate needs a browser with WebAssembly and module worker support.", "bad")
    }
  }

  showSpec()
  for (const button of runButtons) button.addEventListener("click", run, options)
  startWorker()

  return () => {
    inputsVersion++
    subscriptions.abort()
    window.clearTimeout(editTimer)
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
