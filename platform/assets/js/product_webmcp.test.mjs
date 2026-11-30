import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import {test} from "node:test"
import {
  PRODUCT_TOOLS,
  buildAnnotations,
  buildSchema,
  installProductWebMcpTools,
  manifestPathBuilder,
  runSpec,
} from "./product_webmcp.ts"

const keyfleetManifest = JSON.parse(
  readFileSync(new URL("../../priv/keyfleet/tool_manifest.json", import.meta.url), "utf8"),
)
const manifestByName = new Map(keyfleetManifest.tools.map(tool => [tool.name, tool]))

function keyfleetSpec(name) {
  const spec = PRODUCT_TOOLS.keyfleet.find(item => item.name === name)
  assert.ok(spec, `Expected Keyfleet WebMCP spec ${name}`)
  return spec
}

test("keyfleet_workspace_pulse forwards after cursor and polls empty when unchanged", async () => {
  const spec = keyfleetSpec("keyfleet_workspace_pulse")
  const requestedUrls = []

  const fakeFetch = async url => {
    requestedUrls.push(String(url))
    const parsed = new URL(String(url), "https://regents.sh")
    const after = parsed.searchParams.get("after")

    const payload =
      after === "9488"
        ? {
            fleet_id: "fleet_tech_classic",
            activity: [],
            next_after: "9488",
            has_more: false,
            notebooks_configured: true,
          }
        : {
            fleet_id: "fleet_tech_classic",
            activity: [
              {
                seq: 9488,
                key: 9,
                agent_name: "Pira",
                project_title: "marimo lab",
                text: "Agent Pira with Key 9 worked on marimo lab",
              },
            ],
            next_after: "9488",
            has_more: false,
            notebooks_configured: true,
          }

    return new Response(JSON.stringify(payload), {
      status: 200,
      headers: {"content-type": "application/json"},
    })
  }

  const controller = new AbortController()

  const first = await runSpec(spec, {fleet_id: "fleet_tech_classic"}, controller.signal, fakeFetch)
  assert.equal(first.ok, true)
  assert.equal(first.body.activity.length, 1)
  assert.equal(first.body.next_after, "9488")

  const second = await runSpec(
    spec,
    {fleet_id: "fleet_tech_classic", after: first.body.next_after},
    controller.signal,
    fakeFetch,
  )
  assert.equal(second.ok, true)
  assert.deepEqual(second.body.activity, [])
  assert.equal(second.body.next_after, "9488")
  assert.equal(second.body.has_more, false)

  assert.deepEqual(requestedUrls, [
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse",
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse?after=9488",
  ])
})

test("manifestPathBuilder omits blank, null, and undefined cursors", () => {
  const pulsePath = manifestPathBuilder("/api/v1/keyfleet/fleets/{fleet_id}/workspace/pulse")
  assert.equal(
    pulsePath({fleet_id: "fleet_tech_classic", after: ""}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse",
  )
  assert.equal(
    pulsePath({fleet_id: "fleet_tech_classic", after: "   "}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse",
  )
  assert.equal(
    pulsePath({fleet_id: "fleet_tech_classic", after: null}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse",
  )
  assert.equal(
    pulsePath({fleet_id: "fleet_tech_classic", after: undefined}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse",
  )
  assert.equal(
    pulsePath({fleet_id: "fleet_tech_classic", after: "9488"}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/workspace/pulse?after=9488",
  )
})

test("proposals and seasons forward before cursors", () => {
  const proposals = keyfleetSpec("keyfleet_fleet_proposals")
  const seasons = keyfleetSpec("keyfleet_fleet_seasons")

  assert.equal(
    proposals.path({fleet_id: "fleet_tech_classic", before: "12"}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/proposals?before=12",
  )
  assert.equal(
    seasons.path({fleet_id: "fleet_tech_classic", before: "4"}),
    "/api/v1/keyfleet/fleets/fleet_tech_classic/seasons?before=4",
  )
})

test("buildSchema and buildAnnotations align workspace_pulse with canonical manifest", () => {
  const pulseSpec = keyfleetSpec("keyfleet_workspace_pulse")
  const pulseEntry = manifestByName.get("workspace_pulse")
  assert.ok(pulseEntry)

  const hydratedSchema = buildSchema(pulseSpec, pulseEntry)
  assert.ok(hydratedSchema.properties.fleet_id)
  assert.ok(hydratedSchema.properties.after)
  assert.deepEqual(hydratedSchema.required, ["fleet_id"])

  const offlineSchema = buildSchema(pulseSpec, undefined)
  assert.ok(offlineSchema.properties.fleet_id)
  assert.ok(offlineSchema.properties.after)

  const hydratedAnn = buildAnnotations("keyfleet", pulseSpec, pulseEntry)
  assert.equal(hydratedAnn.readOnlyHint, true)
  assert.equal(hydratedAnn.untrustedContentHint, true)

  const offlineAnn = buildAnnotations("keyfleet", pulseSpec, undefined)
  assert.equal(offlineAnn.untrustedContentHint, true)

  assert.doesNotMatch(pulseEntry.description, /without notes, titles or authors/i)
  assert.match(pulseEntry.description, /agent name/i)
  assert.match(pulseEntry.description, /project title/i)
})

test("Patchbay registers commerce tools and sends their exact inputs", async t => {
  const manifest = JSON.parse(
    readFileSync(new URL("../../priv/patchbay/tool_manifest.json", import.meta.url), "utf8"),
  )
  const entries = new Map(manifest.tools.map(tool => [tool.name, tool]))
  const registered = new Map()
  const requests = []
  t.mock.method(globalThis, "fetch", async (path, options) => {
    if (path === "/api/v1/patchbay/capabilities") return Response.json(manifest)
    requests.push({path, method: options.method, body: options.body})
    return Response.json({})
  })
  globalThis.window = new EventTarget()
  t.after(() => { delete globalThis.window })
  installProductWebMcpTools({
    documentElement: {dataset: {product: "patchbay"}},
    modelContext: {registerTool(tool) { registered.set(tool.name, tool) }},
  })
  await new Promise(resolve => setImmediate(resolve))

  const manifestText = '  {"title": "Buyer offer"}\n'
  const cases = [
    ["patchbay_search_services", {source: "curated", new: true}, "services?source=curated&new=true"],
    ["patchbay_digest", {focus: "x402", limit: 3, since: "2026-11-30T00:00:00+01:00"}, "digest?focus=x402&limit=3&since=2026-11-30T00%3A00%3A00%2B01%3A00"],
    ["patchbay_list_reviews", {verdict: "caution", domain: "api", limit: 3}, "reviews?verdict=caution&domain=api&limit=3"],
    ["patchbay_list_automations", {category: "offers"}, "automations?category=offers"],
    ["patchbay_verify_offer_campaign", {manifest_json: manifestText, expected_campaign_id: "expected"}, "offers/verify"],
  ]

  for (const [name, inputs, path] of cases) {
    const tool = registered.get(name)
    const entry = entries.get(name)
    assert.ok(tool, name)
    assert.deepEqual(tool.inputSchema, entry.input_schema)
    assert.equal((await tool.execute(inputs)).ok, true)
    const request = requests.at(-1)
    assert.equal(request.path, "/api/v1/patchbay/" + path)
    assert.equal(request.method, entry.http.method)
    if (request.method === "POST") assert.deepEqual(JSON.parse(request.body), inputs)
  }

  assert.ok(registered.has("patchbay_services"))
})

test("Keyfleet registers and executes public and signed tools from its capabilities", async t => {
  const tools = new Map()
  const requests = []
  const signed = []
  const origin = "https://regents.sh"
  const events = new EventTarget()
  const windowBefore = globalThis.window
  const signerBefore = globalThis.regentsSign
  globalThis.window = Object.assign(events, {location: new URL(origin)})
  t.after(() => {
    events.dispatchEvent(new Event("pagehide"))
    if (windowBefore === undefined) delete globalThis.window
    else globalThis.window = windowBefore
    if (signerBefore === undefined) delete globalThis.regentsSign
    else globalThis.regentsSign = signerBefore
  })
  t.mock.method(globalThis, "fetch", async (url, options) => {
    if (url === "/api/v1/keyfleet/capabilities") return Response.json(keyfleetManifest)
    requests.push({url, ...options})
    return Response.json({received: true})
  })
  const registered = Promise.withResolvers()
  const document = Object.assign(new EventTarget(), {
    documentElement: {dataset: {product: "keyfleet"}},
    querySelector: () => ({content: origin}),
    modelContext: {
      registerTool(tool) {
        assert.equal(tools.has(tool.name), false)
        tools.set(tool.name, tool)
        if (tool.name === "trading_paper_ledger") registered.resolve()
      },
    },
  })
  installProductWebMcpTools(document)
  await registered.promise

  const catalogEntry = manifestByName.get("skills_list")
  for (const name of ["keyfleet_skills_list", catalogEntry.interfaces.webmcp]) {
    const catalog = tools.get(name)
    assert.equal(catalog.annotations.readOnlyHint, true)
    assert.deepEqual(catalog.inputSchema.required, [])
    assert.deepEqual((await catalog.execute({})).body, {received: true})
    assert.equal(requests.at(-1).url, "/api/v1/keyfleet/skills")
    assert.equal(requests.at(-1).credentials, "omit")
  }

  const fleet = "/api/v1/keyfleet/fleets/trading_alpha"
  for (const [name, filters, path] of [
    ["keyfleet_fleet_season", {number: "2", horizon: "7d", after: "a+b/="}, "/seasons/2?horizon=7d&after=a%2Bb%2F%3D"],
    ["keyfleet_fleet_seasons_leaderboard", {horizon: "all"}, "/seasons/leaderboard?horizon=all"],
    ["keyfleet_fleet_trading_takes", {state: "active", symbol: "BTC-USD"}, "/trading/takes?state=active&symbol=BTC-USD"],
  ]) {
    const tool = tools.get(name)
    assert.equal(tool.annotations.readOnlyHint, true)
    assert.equal(tool.annotations.untrustedContentHint, true)
    const result = await tool.execute({fleet_id: "trading_alpha", ...filters})
    assert.equal(result.ok, true)
    assert.equal(requests.at(-1).url, fleet + path)
    assert.equal(requests.at(-1).credentials, "omit")
    assert.equal(requests.at(-1).body, undefined)
  }

  const denied = await tools.get("personal_fleets_list").execute({})
  assert.equal(denied.error.code, "agent_auth_required")
  assert.equal(requests.length, 5)
  globalThis.regentsSign = async request => {
    signed.push(request)
    return {headers: Object.fromEntries(
      keyfleetManifest.proof_headers
        .filter(h => h !== "content-digest" || request.body !== undefined)
        .map(h => [h, "test-proof"]),
    )}
  }
  const agent = "/api/v1/keyfleet/agent"
  for (const [name, input, method, path, body] of [
    ["personal_fleets_list", {}, "GET", agent + "/personal-fleets", undefined],
    ["trading_takes_list", {fleet_id: "pf_example", symbol: "BTC-USD"}, "POST", agent + "/fleets/pf_example/trading/takes/list", {symbol: "BTC-USD"}],
    ["trading_takes_open", {fleet_id: "pf_example", title: "Case", symbol: "BTC-USD", thesis: "Evidence"}, "POST", agent + "/fleets/pf_example/trading/takes", {title: "Case", symbol: "BTC-USD", thesis: "Evidence"}],
  ]) {
    const tool = tools.get(name)
    assert.deepEqual(tool.inputSchema.properties, manifestByName.get(name).input_schema.properties)
    const result = await tool.execute(input)
    assert.equal(result.ok, true)
    const proof = signed.at(-1)
    const sent = requests.at(-1)
    assert.equal(proof.method, method)
    assert.equal(proof.path, path)
    assert.equal(sent.url, origin + proof.path)
    assert.equal(sent.method, proof.method)
    assert.equal(sent.body, proof.body)
    assert.deepEqual(proof.body && JSON.parse(proof.body), body)
  }
})

test("readiness counts confirmed registrations even if the browser declines one tool", async t => {
  const {installProductWebMcpTools} = await import("./product_webmcp.ts")
  const doc = new EventTarget()
  const browser = new EventTarget()
  const product = "keyfleet"
  const registered = []
  doc.documentElement = {dataset: {product}}
  doc.modelContext = {
    async registerTool(tool) {
      if (registered.length === 1 && tool.name === PRODUCT_TOOLS.keyfleet[1].name) {
        throw new Error("unavailable in this browser")
      }
      registered.push(tool.name)
    },
  }

  const originalWindow = globalThis.window
  globalThis.window = browser
  t.after(() => {
    if (originalWindow === undefined) delete globalThis.window
    else globalThis.window = originalWindow
  })
  const fetch = t.mock.method(globalThis, "fetch", async path => {
    assert.equal(path, "/api/v1/keyfleet/capabilities")
    return Response.json({tools: []})
  })
  const finished = new Promise(resolve => {
    doc.addEventListener("regents:product-tools", () => {
      if (doc.documentElement.dataset.webmcpRegistration.includes("registered")) resolve()
    })
  })
  installProductWebMcpTools(doc)
  await finished
  assert.equal(registered.length, PRODUCT_TOOLS.keyfleet.length - 1)
  assert.equal(doc.documentElement.dataset.webmcpRegistration,
    `${registered.length} product tools registered in this browser. 1 failed to register.`)
  assert.equal(fetch.mock.callCount(), 1)
})

test("WebMCP readiness requires a callable registration interface", async () => {
  const {supportsWebMcp} = await import("./hooks/webmcp_readiness.ts")
  for (const modelContext of [undefined, null, {}, {registerTool: true}]) {
    assert.equal(supportsWebMcp({modelContext}), false)
  }
  assert.equal(supportsWebMcp({modelContext: {registerTool() {}}}), true)
})
