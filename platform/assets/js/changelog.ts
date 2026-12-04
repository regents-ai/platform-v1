/** The product links and release disclosures work without JavaScript. */
export function installChangelog() {
  const page = document.querySelector<HTMLElement>("[data-changelog]")
  if (!page) return

  const bulk = page.querySelector<HTMLButtonElement>("[data-changelog-bulk]")
  if (bulk) {
    const label = bulk.querySelector<HTMLElement>("[data-changelog-bulk-label]")!
    const groups = [...page.querySelectorAll<HTMLDetailsElement>("[data-changelog-group]")]
    const sync = () => {
      const expanded = groups.every(group => group.open)
      bulk.toggleAttribute("data-expanded", expanded)
      label.textContent = expanded ? "Collapse all" : "Expand all"
    }

    bulk.addEventListener("click", () => {
      const expand = groups.some(group => !group.open)
      for (const group of groups) group.open = expand
      sync()
    })
    for (const group of groups) group.addEventListener("toggle", sync)
    bulk.hidden = false
    sync()
  }

  const index = [...page.querySelectorAll<HTMLAnchorElement>("[data-changelog-index]")]
  if (index.length) {
    const releases = index.flatMap(link => {
      const row = document.getElementById(link.hash.slice(1))
      return row ? [{link, row}] : []
    })
    let active: HTMLAnchorElement | undefined
    let pending = 0
    const mark = (link: HTMLAnchorElement) => {
      if (link === active) return
      active?.removeAttribute("aria-current")
      link.setAttribute("aria-current", "location")
      active = link
    }
    const markVisible = () => {
      pending = 0
      const first = releases[0]
      if (!first) return
      const margin = Number.parseFloat(getComputedStyle(first.row).scrollMarginBlockStart) || 0
      const padding = Number.parseFloat(getComputedStyle(document.documentElement).scrollPaddingBlockStart) || 0
      const line = margin + padding + 4
      const atBottom = window.scrollY > 0 &&
        window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 1
      if (atBottom) {
        // A link near the end can reach the bottom before its heading reaches the top.
        const target = releases.find(({link, row}) =>
          link.hash === window.location.hash && row.getBoundingClientRect().top >= line - 4)
        mark((target ?? releases[releases.length - 1]).link)
        return
      }

      let visible = first
      for (const entry of releases) {
        if (entry.row.getBoundingClientRect().top > line) break
        visible = entry
      }
      mark(visible.link)
    }
    const markLocation = () => {
      const current = index.find(link => link.hash === window.location.hash)
      if (current) mark(current)
      else markVisible()
    }
    window.addEventListener("hashchange", markLocation)
    window.addEventListener("scroll", () => {
      if (!pending) pending = requestAnimationFrame(markVisible)
    }, {passive: true})
    markLocation()
  }

  const products = page.querySelector<HTMLElement>("[data-changelog-products]")
  const current = products?.querySelector<HTMLElement>("[aria-current='page']")
  if (products && current && products.scrollWidth > products.clientWidth) {
    const strip = products.getBoundingClientRect()
    const link = current.getBoundingClientRect()
    if (link.left < strip.left || link.right > strip.right) {
      products.scrollBy({left: link.left + link.width / 2 - (strip.left + strip.width / 2), behavior: "instant"})
    }
  }
}
