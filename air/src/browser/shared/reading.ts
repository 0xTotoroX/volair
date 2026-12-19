// INPUT: 阅读视图发布的正文、滚动区及伴随面板挂载点。
// OUTPUT: 同一隔离环境内的阅读区域订阅、正文标题定位及局部样式工具。
// POS: 阅读与大纲分别打包时共用的小型 DOM 协议。
// PROTOCOL: 同一标签页的 isolated world 以全局 Symbol 共享区域。发布者只撤回自己的区域。

export type ReadingRegion = {
  content: HTMLElement
  scroller: HTMLElement
  companion: HTMLElement
}

type Listener = (region: ReadingRegion | null) => void

type ReadingState = {
  region: ReadingRegion | null
  listeners: Set<Listener>
}

const key = Symbol.for("volair.air.browser.reading-region.v1")

function state(): ReadingState {
  const world = globalThis as typeof globalThis & { [key]?: ReadingState }
  return world[key] ??= { region: null, listeners: new Set() }
}

function notify(shared: ReadingState): void {
  for (const listener of shared.listeners) {
    listener(shared.region)
  }
}

export function publishReadingRegion(region: ReadingRegion): () => void {
  const shared = state()
  shared.region = region
  notify(shared)
  return () => {
    if (shared.region !== region) return
    shared.region = null
    notify(shared)
  }
}

export function observeReadingRegion(listener: Listener, signal: AbortSignal): void {
  if (signal.aborted) return
  const shared = state()
  listener(shared.region)
  if (signal.aborted) return
  shared.listeners.add(listener)
  signal.addEventListener("abort", () => shared.listeners.delete(listener), { once: true })
}

export const headingSelector = "h1,h2,h3,h4,h5,h6,[role~='heading']"

export function headingLevel(element: Element): number {
  if (/^h[1-6]$/.test(element.localName)) return Number(element.localName[1])
  const explicit = Number(element.getAttribute("aria-level"))
  return Number.isInteger(explicit) && explicit > 0 ? Math.min(6, explicit) : 2
}

export const peripheralContent = [
  "nav", "aside", "footer", "form", "dialog", "[role~='navigation']", "[role~='complementary']",
  "[role~='banner']", "[role~='contentinfo']", "[role~='dialog']", "[data-air-reader]", "[data-air-outline]",
].join(",")

export function visible(element: Element): boolean {
  return element.getClientRects().length > 0 &&
    (element.checkVisibility?.({ checkOpacity: true, checkVisibilityCSS: true }) ??
      getComputedStyle(element).visibility === "visible")
}

export function activeElement(): Element | null {
  let active = document.activeElement
  while (active?.shadowRoot?.activeElement) active = active.shadowRoot.activeElement
  return active
}

export function installStyle(root: ShadowRoot, css: string): void {
  // 构造样式表避免受原页内联样式策略影响，规则保持在自己的 Shadow DOM。
  const sheet = new CSSStyleSheet()
  sheet.replaceSync(css)
  root.adoptedStyleSheets = [sheet]
}

export function closeButton(label: string): HTMLButtonElement {
  const button = document.createElement("button")
  button.type = "button"
  button.className = "close"
  button.textContent = "×"
  button.setAttribute("aria-label", label)
  button.title = label
  return button
}
