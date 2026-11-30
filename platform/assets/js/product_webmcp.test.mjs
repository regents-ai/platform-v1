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
