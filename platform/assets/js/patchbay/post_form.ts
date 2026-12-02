import type {Hook} from "../hook_composition"

const FIELD_NAMES = ["goal", "site_url", "details", "thread_kind", "topic_tags"].map(
  name => `ask[${name}]`,
)
const DETAILS_FIELDS = new Set(["ask[details]", "ask[thread_kind]", "ask[topic_tags]"])

type ReachPayload = {to?: string; line?: string}

type PostFormHook = {
  el: HTMLFormElement
  handleEvent(event: "pb:reach", callback: (payload: ReachPayload) => void): void
  handleEvent(event: "pb:previewed", callback: () => void): void
  cleanup?: () => void
}

function safeStorage(): Storage | null {
  try {
    return window.sessionStorage
  } catch {
    return null
  }
}

function saveDraft(form: HTMLFormElement, key: string): void {
  const storage = safeStorage()
  if (!storage) return
  const draft: Record<string, string> = {}
  let hasValue = false
  for (const name of FIELD_NAMES) {
    const field = form.elements.namedItem(name)
    if (field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement) {
      if (field.value.trim() !== "") hasValue = true
      draft[name] = field.value
    }
  }
  try {
    if (hasValue) storage.setItem(key, JSON.stringify(draft))
    else storage.removeItem(key)
  } catch {
    // Storage quota or restricted mode; skip persisting draft.
  }
}

function restoreDraft(form: HTMLFormElement, key: string): void {
  const storage = safeStorage()
  if (!storage) return
  let raw: string | null = null
  try {
    raw = storage.getItem(key)
  } catch {
    return
  }
  if (!raw) return
  try {
    const draft = JSON.parse(raw) as Record<string, string>
    let openDetails = false
    for (const name of FIELD_NAMES) {
      const value = draft[name]
      if (typeof value !== "string" || value === "") continue
      const field = form.elements.namedItem(name)
      if (field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement) {
        if (field.value === "") field.value = value
        if (DETAILS_FIELDS.has(name)) openDetails = true
      }
    }
    if (openDetails) {
      const details = form.querySelector<HTMLDetailsElement>("#pb-hero-details")
      if (details) details.open = true
    }
  } catch {
    storage.removeItem(key)
  }
}

export const PostForm: Hook = {
  mounted(this: PostFormHook) {
    const form = this.el
    const doc = form.ownerDocument
    const draftKey = `pb-hero-draft:${form.dataset.pbHome ?? "/patchbay/forum"}`

    restoreDraft(form, draftKey)

    const onSignInClick = (event: Event) => {
      if (!(event.target instanceof Element)) return
      if (!event.target.closest("[data-account-target='sign-in']")) return
      saveDraft(form, draftKey)
      form.closest("dialog")?.close()
    }

    const onSubmit = (event: SubmitEvent) => {
      const submitter = event.submitter
      if (!submitter?.hasAttribute("data-pb-post")) return
      if (form.dataset.pbSignedIn === "true") {
        safeStorage()?.removeItem(draftKey)
        return
      }
      event.preventDefault()
      event.stopPropagation()
      saveDraft(form, draftKey)
      form.closest("dialog")?.close()
      const signInBtn =
        doc.querySelector<HTMLElement>("#account-control [data-account-target='sign-in']") ??
        doc.querySelector<HTMLElement>("[data-account-target='sign-in']")
      signInBtn?.click()
    }

    doc.addEventListener("click", onSignInClick, {capture: true})
    form.addEventListener("submit", onSubmit)

    this.handleEvent("pb:reach", ({to}) => {
      if (!to) return
      const target = doc.getElementById(to)
      if (!target) return
      const details = target.closest<HTMLDetailsElement>("details")
      if (details) details.open = true
      target.scrollIntoView({block: "nearest"})
      if (target instanceof HTMLElement) target.focus()
    })

    this.handleEvent("pb:previewed", () => {
      form.querySelector<HTMLElement>("#pb-hero-preview")?.scrollIntoView({block: "nearest"})
    })

    this.cleanup = () => {
      doc.removeEventListener("click", onSignInClick, {capture: true})
      form.removeEventListener("submit", onSubmit)
    }
  },

  destroyed(this: PostFormHook) {
    this.cleanup?.()
  },
}
