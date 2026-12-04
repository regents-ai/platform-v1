const { chromium } = require('playwright')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const path = require('node:path')
const { execFileSync } = require('node:child_process')

const origin = 'https://regents.sh'
const products = ['patchbay', 'keyfleet', 'autolaunch', 'techtree']
const example = {
  patchbay: 'patchbay_read_site_directory',
  keyfleet: 'keyfleet_fleets_list',
  autolaunch: 'autolaunch_opportunities',
  techtree: 'techtree_publications',
}
const out = { origin, startedAt: new Date().toISOString(), results: [] }
const key = '`'
const codeNames = value => Array.from(value.matchAll(/`([a-z][a-z0-9_]+)`/g), m => m[1])
const unique = values => [...new Set(values)]
const equalSets = (a, b, label) => assert.deepEqual([...a].sort(), [...b].sort(), label)

function liveRelease() {
  const releases = JSON.parse(
    execFileSync('fly', ['releases', '-a', 'regents-sh-web', '--json'], { encoding: 'utf8' })
  )
  const release = releases[0]
  const machines = JSON.parse(
    execFileSync('fly', ['machines', 'list', '-a', 'regents-sh-web', '--json'], { encoding: 'utf8' })
  )
  const serving = machines.filter(m => m.state === 'started')
  assert.equal(release.Status, 'complete')
  assert.ok(serving.length > 0)
  for (const m of serving) assert.ok(release.ImageRef.endsWith(':' + m.image_ref.tag))
  const revisions = unique(serving.map(m => m.image_ref.labels['org.opencontainers.image.revision']))
  assert.equal(revisions.length, 1)
  assert.match(revisions[0], /^[0-9a-f]{40}$/)
  return { version: release.Version, revision: revisions[0], image: release.ImageRef }
}

async function runChecks(context) {
  const active = '.workspace-product--current a[aria-current]'
  async function check(group, name, fn) {
    const page = await context.newPage()
    page.setDefaultTimeout(12000)
    const result = { group, name }
    try {
      result.observed = await fn(page)
      result.ok = true
    } catch (e) {
      result.ok = false
      result.error = e.stack || e.message
      result.url = page.url()
      process.exitCode = 1
    } finally {
      out.results.push(result)
      console.log(result.ok ? 'OK' : 'FAIL', group, name, result.error?.slice(0, 400) || '')
      await page.close()
    }
  }
  async function go(page, url) {
    const response = await page.goto(url, { waitUntil: 'load' })
    assert.equal(response.status(), 200, url)
  }
  async function md(url) {
    const response = await context.request.get(url, { headers: { accept: 'text/markdown' } })
    assert.equal(response.status(), 200, url)
    assert.match(response.headers()['content-type'], /markdown|text\/plain/)
    return response.text()
  }
  function browserColumnNames(markdown, columns) {
    let index = -1
    const names = []
    for (const line of markdown.split('\n')) {
      if (!line.startsWith('|')) {
        index = -1
        continue
      }
      const cells = line
        .split('|')
        .slice(1, -1)
        .map(c => c.trim())
      const header = cells.findIndex(c => columns.includes(c))
      if (header >= 0) {
        index = header
        continue
      }
      if (index >= 0) names.push(...codeNames(cells[index] || ''))
    }
    return names
  }
  async function current(page, text) {
    await page.waitForFunction(
      ({ s, text }) => {
        const links = Array.from(document.querySelectorAll(s))
        return links.length === 1 && links[0].textContent.trim() === text
      },
      { s: active, text }
    )
    return (await page.locator(active).innerText()).trim()
  }
  async function select(page, name) {
    await page.locator('.workspace-product--current').getByRole('link', { name, exact: true }).click()
    await current(page, name)
  }
  async function docs() {
    for (const product of products) {
      await check('Docs Open', product, async page => {
        const docsUrl = '/docs/' + product
        const dest = '/' + product + '/app'
        await go(page, docsUrl)
        const label = 'Open ' + product[0].toUpperCase() + product.slice(1)
        const links = page.getByRole('link', { name: label, exact: true })
        await links.first().waitFor({ state: 'visible' })
        const hrefs = await links.evaluateAll(nodes => nodes.map(x => x.getAttribute('href')))
        const sections = await page.locator('a[href]').evaluateAll(
          (nodes, prefix) =>
            Array.from(
              new Set(
                nodes
                  .map(a => new URL(a.href))
                  .filter(u => u.origin === location.origin && u.pathname.startsWith(prefix))
                  .map(u => u.pathname)
              )
            ).sort(),
          docsUrl + '/'
        )
        assert.ok(hrefs.length)
        assert.ok(
          hrefs.every(h => h === dest),
          JSON.stringify(hrefs)
        )
        await links.first().click()
        await page.waitForURL(u => u.origin === origin && u.pathname === dest)
        const heading = await page.locator('h1').first().innerText()
        assert.ok(heading.trim())
        const landed = new URL(page.url()).pathname
        for (const section of sections) {
          const sectionPage = await context.newPage()
          try {
            await go(sectionPage, section)
            const openLinks = sectionPage.getByRole('link', { name: label, exact: true })
            await openLinks.first().waitFor({ state: 'visible' })
            const targets = await openLinks.evaluateAll(nodes => nodes.map(a => a.getAttribute('href')))
            assert.ok(
              targets.length > 0 && targets.every(h => h === dest),
              section + ' ' + JSON.stringify(targets)
            )
            await openLinks.first().click()
            await sectionPage.waitForURL(u => u.origin === origin && u.pathname === dest)
            await sectionPage.locator('h1').first().waitFor({ state: 'visible' })
          } catch (error) {
            throw new Error(section + ' Open link: ' + error.message)
          } finally {
            await sectionPage.close()
          }
        }
        return { from: docsUrl, label, hrefs, landed, heading, sections, pagesClicked: 1 + sections.length }
      })
    }
  }
  async function sidebar() {
    await check('Sidebar', 'Patchbay clicks', async page => {
      await go(page, '/patchbay/app')
      await select(page, 'Threads')
      assert.equal(new URL(page.url()).pathname, '/patchbay/forum')
      assert.equal(await page.locator('.workspace-product--current').getByRole('link', { name: 'Ask', exact: true }).count(), 0)
      const compose = page.locator('#pb-ask summary').first()
      await compose.click()
      await page.locator('#pb-ask[open]').waitFor()
      await current(page, 'Threads')
      await compose.click()
      assert.equal(await page.locator('#pb-ask[open]').count(), 0)
      return ['Threads', 'Question form opened and closed on Threads']
    })
    await check('Sidebar', 'Keyfleet clicks and Escape', async page => {
      await go(page, '/keyfleet/app')
      await current(page, 'Home')
      await select(page, 'Buy Classic Keys')
      await page.locator('#buy-key[open]').waitFor()
      assert.equal(new URL(page.url()).searchParams.get('buy'), '1')
      await page.keyboard.press('Escape')
      await page.locator('#buy-key').waitFor({ state: 'hidden' })
      await current(page, 'Home')
      return ['Home', 'Buy Classic Keys with dialog open', 'Home after Escape']
    })
    const routes = [
      ['/patchbay/forum?ask=1&q=wallet', 'Threads'],
      ['/patchbay/forum?q=wallet', 'Threads'],
      ['/patchbay/forum?goal=docs', 'Threads'],
      ['/patchbay/forum?site_url=regents.sh&tool=lookup', 'Threads'],
      ['/patchbay/forum?topic_tags=help', 'Threads'],
      ['/patchbay/forum?goal=%20%20', 'Threads'],
      ['/patchbay/cloak', 'Threads'],
      ['/keyfleet/app?buy=1', 'Buy Classic Keys'],
      ['/keyfleet/app?buy=0', 'Home'],
    ]
    for (const [route, expected] of routes)
      await check('Sidebar', route, async page => {
        await go(page, route)
        if (route.includes('?ask=1')) {
          const destination = new URL(page.url())
          assert.equal(destination.pathname, '/patchbay/forum')
          assert.equal(destination.search, '?q=wallet')
          assert.equal(destination.hash, '#pb-compose')
          await page.locator('#pb-compose').waitFor({ state: 'visible' })
        }
        return current(page, expected)
      })
  }
  async function registration(page, marker) {
    await page.waitForFunction(async name => {
      const root = document.documentElement
      if (
        ['patchbay', 'keyfleet', 'autolaunch', 'techtree'].includes(root.dataset.product) &&
        !root.dataset.webmcpRegistration?.includes('product tools registered in this browser.')
      )
        return false
      return (await document.modelContext?.getTools())?.some(t => t.name === name)
    }, marker)
    return page.evaluate(async () => (await document.modelContext.getTools()).map(t => t.name).sort())
  }
  async function tools() {
    for (const product of [...products, 'regents']) {
      const dest = product === 'regents' ? '/app' : '/' + product + '/app'
      await check('Browser tools', product + ' dialog and catalog', async page => {
        await go(page, dest)
        await page.locator('#shell-agent-tools-button').click()
        const dialog = page.locator('#shell-agent-tools')
        await dialog.waitFor({ state: 'visible' })
        const shown = await dialog.locator('.agent-tools__tool code').allTextContents()
        const copy = await dialog.locator('#shell-agent-tools-copy').getAttribute('data-copy-text')
        const response = await context.request.get('/api/v1/site-tools/' + product)
        assert.equal(response.status(), 200)
        const names = (await response.json()).tools.map(t => t.name)
        const registered = await registration(page, example[product] || 'regents_health')
        assert.ok(shown.length)
        assert.equal(shown.length, unique(shown).length)
        equalSets(shown, names, 'published catalog and dialog')
        equalSets(
          shown,
          copy
            .split('\n')
            .filter(l => l.startsWith(key) && l.endsWith(key))
            .map(l => l.slice(1, -1)),
          'copy and dialog'
        )
        equalSets(
          shown.filter(n => !registered.includes(n)),
          [],
          'unregistered dialog names'
        )
        return {
          dest,
          shown: shown.length,
          registered: registered.length,
          missing: [],
          copyMatches: true,
          names: shown,
        }
      })
      if (product === 'regents') continue
      await check('Browser tools', product + ' guides', async page => {
        await go(page, dest)
        const registered = await registration(page, example[product])
        const guidePath = '/' + product + '/skill.md'
        const skill = await md(guidePath)
        const first = skill.split('\n').find(l => l.includes('For WebMCP') && l.includes(dest))
        assert.ok(first?.includes(key + example[product] + key), guidePath + ' first call')
        const guides = { [guidePath]: [example[product]] }
        if (product === 'patchbay' || product === 'keyfleet') {
          const route = product === 'patchbay' ? '/docs/patchbay/tools' : '/docs/keyfleet/reference'
          const docPage = await context.newPage()
          try {
            await go(docPage, route)
            const column = product === 'patchbay' ? 'Browser tool' : 'Browser WebMCP'
            const names = await docPage.locator('table').evaluateAll(
              (tables, label) =>
                tables.flatMap(table => {
                  const i = Array.from(table.querySelectorAll('thead th')).findIndex(
                    h => h.textContent.trim() === label
                  )
                  if (i === -1) return []
                  return Array.from(table.querySelectorAll('tbody tr')).flatMap(row =>
                    Array.from(row.cells[i].querySelectorAll('code'), el => el.textContent.trim())
                  )
                }),
              column
            )
            assert.ok(names.includes(product === 'patchbay' ? 'patchbay_search_threads' : example.keyfleet))
            const markdown = await md(route)
            const mdNames = browserColumnNames(markdown, [column])
            equalSets(names, mdNames, 'HTML and Markdown browser names')
            guides[route] = unique(names)
          } finally {
            await docPage.close()
          }
        }
        if (product === 'patchbay') {
          const route = '/docs/patchbay/webmcp'
          const section = (await md(route)).split('## First calls\n')[1].split('\n## ')[0]
          guides[route] = unique(
            section
              .split('\n')
              .filter(l => /^\d+\./.test(l))
              .flatMap(codeNames)
          )
          assert.ok(guides[route].includes('patchbay_help'))
          for (const harness of ['claude', 'dots', 'grokbot', 'hermes', 'muse']) {
            const url = '/patchbay/' + harness + '/agents.md'
            const body = await md(url)
            assert.ok(body.includes('patchbay_search_threads'), url)
            if (harness === 'grokbot') assert.ok(body.includes('/docs/patchbay/webmcp'), url)
            guides[url] = ['patchbay_search_threads']
          }
        }
        if (product === 'autolaunch') {
          const section = skill.split('## Browser tools\n')[1].split('\n## ')[0]
          guides[guidePath] = unique([
            ...guides[guidePath],
            ...section
              .split('\n')
              .filter(l => l.startsWith('- ' + key))
              .map(l => codeNames(l)[0]),
          ])
          const guide = '/docs/autolaunch/agents'
          guides[guide] = unique(browserColumnNames(await md(guide), ['WebMCP Tool', 'WebMCP']))
          assert.ok(guides[guide].includes('autolaunch_auctions'))
        }
        if (product === 'techtree') {
          const section = skill.split('## Browser tools\n')[1].split('Paired agents can also')[0]
          guides[guidePath] = unique([...guides[guidePath], ...codeNames(section)])
          const guide = '/docs/techtree/browser-agents'
          guides[guide] = unique(browserColumnNames(await md(guide), ['Tool']))
          assert.ok(guides[guide].includes('techtree_catalog'))
        }
        const gaps = Object.entries(guides).flatMap(([route, names]) =>
          names.filter(n => !registered.includes(n)).map(n => ({ route, name: n }))
        )
        assert.deepEqual(gaps, [], 'Unregistered browser names: ' + JSON.stringify(gaps))
        return { dest, guides, missing: gaps }
      })
      if (product === 'patchbay' || product === 'keyfleet')
        await check('Browser tools', product + ' guided first call', async page => {
          await go(page, dest)
          await registration(page, example[product])
          const result = await page.evaluate(async name => {
            const tool = (await document.modelContext.getTools()).find(t => t.name === name)
            const response = JSON.parse(await document.modelContext.executeTool(tool, {}))
            return { ok: response.ok, status: response.status, bodyKeys: Object.keys(response.body ?? {}) }
          }, example[product])
          assert.equal(result.status, 200)
          assert.equal(result.ok, true)
          return { name: example[product], ...result }
        })
    }
  }
  async function techtreeIdentity() {
    await check(
      'Browser tools',
      'Techtree identity in both guides and both browser registries',
      async page => {
        const name = 'regents_agent_whoami'
        const stale = 'agent_whoami'
        const guide = '/docs/techtree/browser-agents'
        const markdown = []
        for (const [url, expectedCount] of [
          ['/techtree/skill.md', 1],
          [guide, 2],
        ]) {
          const names = codeNames(await md(url))
          assert.equal(names.filter(n => n === name).length, expectedCount, url)
          assert.ok(!names.includes(stale), url)
          markdown.push({ url, occurrences: expectedCount })
        }
        await go(page, guide)
        const codes = await page.locator('main code').allTextContents()
        assert.equal(codes.filter(n => n === name).length, 2)
        assert.ok(!codes.includes(stale))
        const row = page.getByRole('row').filter({ has: page.getByText(name, { exact: true }) })
        await row.waitFor({ state: 'visible' })
        assert.equal(await row.count(), 1, 'HTML guide names the identity tool in one table row')
        assert.ok((await row.innerText()).includes('GET /api/agents/v1/whoami'))
        const registry = []
        for (const url of ['/techtree', '/techtree/app']) {
          await go(page, url)
          const names = await registration(page, example.techtree)
          assert.ok(names.includes(name), url)
          assert.ok(!names.includes(stale), url)
          registry.push({ url, name, oldNameRegistered: false })
        }
        return { name, markdown, html: { url: guide, occurrences: 2 }, registry }
      }
    )
  }
  await docs()
  await sidebar()
  await tools()
  await techtreeIdentity()
  const health = await context.request.get('/api/v1/health')
  assert.equal(health.status(), 200)
  out.health = await health.json()
  assert.equal(out.health.status, 'ok')
}

async function main() {
  let browser
  try {
    out.releaseBefore = liveRelease()
    browser = await chromium.launch({
      channel: 'chrome',
      args: ['--enable-blink-features=WebMCP,WebMCPTesting'],
    })
    out.chrome = browser.version()
    const context = await browser.newContext({ baseURL: origin, viewport: { width: 1440, height: 950 } })
    await runChecks(context)
    out.releaseAfter = liveRelease()
    assert.deepEqual(out.releaseAfter, out.releaseBefore, 'production release changed during verification')
  } catch (error) {
    out.error = error.message
    console.error(error.message)
    process.exitCode = 1
  } finally {
    await browser?.close()
    out.finishedAt = new Date().toISOString()
    const docsChecks = out.results.filter(r => r.group === 'Docs Open' && r.ok)
    const dialogChecks = out.results.filter(r => r.name.endsWith(' dialog and catalog') && r.ok)
    out.summary = {
      checks: out.results.length,
      successful: out.results.filter(r => r.ok).length,
      docsPages: docsChecks.reduce((total, r) => total + r.observed.pagesClicked, 0),
      dialogEntries: dialogChecks.reduce((total, r) => total + r.observed.shown, 0),
      dialogs: Object.fromEntries(dialogChecks.map(r => [r.name.split(' ')[0], r.observed.shown])),
    }
    const directory = path.resolve(__dirname, '../tmp/live-verification')
    const report = path.join(directory, out.startedAt.replace(/:/g, '-') + '.json')
    await fs.mkdir(directory, { recursive: true })
    await fs.writeFile(report, JSON.stringify(out, null, 2) + '\n', { flag: 'wx' })
    console.log(`${out.summary.successful} of ${out.summary.checks} browser checks passed.`)
    console.log(`Report written to ${report}`)
  }
}
main().catch(e => {
  console.error(e.message)
  process.exitCode = 1
})
