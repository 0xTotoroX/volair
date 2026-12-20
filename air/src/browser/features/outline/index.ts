// INPUT: 当前网页或共享阅读区域、宿主取消信号、关闭回调及本次是否随阅读开启。
// OUTPUT: 可独立使用的标题侧栏、折叠状态、跳转与当前章节反馈。
// POS: 浏览器 Air 网页大纲入口，随阅读区域出现或撤回切换目录来源。
// PROTOCOL: 关闭交回宿主。取消时移除自己的 DOM、订阅、监听和待处理帧。

import { purple, darkAccent } from "../../ui/theme.mjs"
import {
  activeElement, closeButton, headingLevel, headingSelector, installStyle, observeReadingRegion,
  peripheralContent, type ReadingRegion, visible,
} from "../../shared/reading"

const style = `
:host {
  all: initial !important;
  box-sizing: border-box !important;
  position: fixed !important;
  inset: 64px 14px auto auto !important;
  z-index: 2147483647 !important;
  inline-size: min(288px, calc(100vw - 28px)) !important;
  block-size: auto !important;
  max-block-size: none !important;
  max-inline-size: none !important;
  margin: 0 !important;
  padding: 0 !important;
  border: 0 !important;
  overflow: visible !important;
  background: transparent !important;
  color: inherit !important;
  direction: ltr !important;
}
nav {
  --panel: #fffeff;
  --ink: #282d35;
  --muted: #566170;
  --line-color: #dce1e8;
  --accent: ${purple};
  box-sizing: border-box;
  display: flex;
  flex-direction: column;
  max-block-size: min(680px, calc(100dvh - 80px));
  border: 1px solid var(--line-color);
  border-radius: 8px;
  overflow: hidden;
  background: var(--panel);
  color: var(--ink);
  color-scheme: light;
  font: 14px/1.45 system-ui, sans-serif;
}
@media (prefers-color-scheme: dark) {
  nav {
    --panel: #1f1f20;
    --ink: #e5e9ef;
    --muted: #b4bbca;
    --line-color: #404754;
    --accent: ${darkAccent};
    color-scheme: dark;
  }
}
:host([data-reading]) nav {
  --panel: transparent;
  border: 0;
  border-radius: 0;
  --ink: var(--foreground);
  --muted: var(--secondary);
  --line-color: var(--line);
  --accent: var(--link);
  color-scheme: inherit;
}
header {
  flex: 0 0 auto;
  min-block-size: 42px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 4px 10px 0 18px;
  color: var(--muted);
}
strong { font-size: 14px; font-weight: 500; letter-spacing: .04em; }
:host([data-reading]) header { padding-inline-start: 10px; }
:host([data-reading]) .scroller { padding-inline: 0 8px; scrollbar-width: none; }
:host([data-reading]) .scroller::-webkit-scrollbar { display: none; }
@media (min-width: 800px) {
  :host([data-reading]) { inset-block-start: calc(42px + clamp(28px, 6vw, 84px)) !important; }
  :host([data-reading]) nav { max-block-size: min(720px, calc(100dvh - 154px)); }
}
button {
  appearance: none;
  border: 0;
  border-radius: 4px;
  background: transparent;
  font: inherit;
  color: inherit;
  cursor: pointer;
}
button:hover { color: var(--accent); }
button:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; }
.close {
  flex: 0 0 36px;
  block-size: 36px;
  padding: 0;
  font-size: 24px;
  line-height: 1;
  color: var(--muted);
}
.scroller { overflow: auto; overscroll-behavior: contain; padding: 8px; }
ol { list-style: none; margin: 0; padding: 0; }
.row {
  display: flex;
  align-items: start;
  padding-inline-start: calc(var(--depth) * 15px);
  margin-block: 1px;
}
.fold, .space {
  flex: 0 0 20px;
  block-size: 32px;
  padding: 0;
  color: var(--muted);
  font-size: 15px;
}
.fold > span { display: inline-block; }
.fold[aria-expanded="true"] > span { rotate: 90deg; }
.jump {
  flex: 1;
  min-inline-size: 0;
  min-block-size: 32px;
  padding: 6px 6px;
  color: var(--muted);
  text-align: start;
  overflow-wrap: anywhere;
}
.jump[aria-current] {
  color: var(--accent);
  font-weight: 680;
}
.empty { color: var(--muted); margin: 8px 10px 10px; }
@media (width < 800px) {
  :host {
    inset: auto 10px 10px !important;
    inline-size: auto !important;
  }
  :host([data-reading]) { display: block !important; position: static !important; }
  :host([data-reading]) nav { border-block-start: 1px solid var(--line-color); }
  nav { max-block-size: min(calc(40dvh - 16px), 314px); }
}
`

const outsideContent = `${peripheralContent},[hidden],[aria-hidden='true'],[inert]`

type Heading = { element: HTMLElement; label: string; level: number }
type Entry = Heading & {
  jump: HTMLButtonElement
  fold?: HTMLButtonElement
  children?: HTMLOListElement
  parent?: Entry
}
type Branch = { level: number; list: HTMLOListElement; entry?: Entry }

function collectHeadings(region: ReadingRegion | null): Heading[] {
  const root = region?.content ?? document.body
  if (!root) return []
  const mainHeadings: Heading[] = []
  const allHeadings: Heading[] = []
  for (const element of root.querySelectorAll(headingSelector)) {
    if (!(element instanceof HTMLElement) || !visible(element)) continue
    const excluded = element.closest(outsideContent)
    if (excluded && root.contains(excluded)) continue
    const label = (element.getAttribute("aria-label") || element.innerText).replace(/\s+/g, " ").trim()
    if (!label) continue
    const heading = { element, label, level: headingLevel(element) }
    allHeadings.push(heading)
    if (element.closest("main,article,[role~='main'],[role~='article']")) mainHeadings.push(heading)
  }
  return region || !mainHeadings.length ? allHeadings : mainHeadings
}

export function openOutline(signal: AbortSignal, close: () => void, attached = false): void {
  if (signal.aborted) return
  if (document.querySelector("[data-air-outline]")) throw new Error("网页大纲已打开")
  const previousFocus = activeElement()
  const host = document.createElement("div")
  host.dataset.airOutline = ""
  const shadow = host.attachShadow({ mode: "open" })
  installStyle(shadow, style)

  const nav = document.createElement("nav")
  nav.setAttribute("aria-labelledby", "air-outline-title")
  const header = document.createElement("header")
  const title = document.createElement("strong")
  title.id = "air-outline-title"
  const dismiss = closeButton("关闭网页大纲")
  header.append(title, dismiss)
  const listScroller = document.createElement("div")
  listScroller.className = "scroller"
  nav.append(header, listScroller)
  shadow.append(nav)

  let region: ReadingRegion | null = null
  let entries: Entry[] = []
  let active: Entry | undefined
  let clicked: { entry: Entry; top: number } | undefined
  let rendered = false
  let contentChanged = false
  let frame = 0
  const folded = new WeakSet<HTMLElement>()

  function select(entry: Entry | undefined): void {
    for (let parent = entry?.parent; parent; parent = parent.parent) {
      if (folded.has(parent.element)) entry = parent
    }
    if (active === entry) return
    active?.jump.removeAttribute("aria-current")
    active = entry
    active?.jump.setAttribute("aria-current", "location")
  }

  function setFold(entry: Entry, list: HTMLOListElement, collapsed: boolean): void {
    if (collapsed) folded.add(entry.element)
    else folded.delete(entry.element)
    list.hidden = collapsed
    entry.fold?.setAttribute("aria-expanded", String(!collapsed))
    entry.fold?.setAttribute("aria-label", `${collapsed ? "展开" : "折叠"} ${entry.label}`)
  }

  function render(headings: Heading[]): void {
    if (rendered && headings.length === entries.length && headings.every((heading, index) =>
      heading.element === entries[index].element && heading.label === entries[index].label &&
      heading.level === entries[index].level,
    )) return
    rendered = true
    const focus = shadow.activeElement
    const focusedEntry = entries.find(entry => focus && (entry.jump === focus || entry.fold === focus))
    const position = listScroller.scrollTop
    const selectedElement = clicked?.entry.element
    const tree = document.createElement("ol")
    const branches: Branch[] = [{ level: 0, list: tree }]
    entries = []
    select(undefined)

    for (const [index, heading] of headings.entries()) {
      while (branches.length > 1 && branches.at(-1)!.level >= heading.level) branches.pop()
      const item = document.createElement("li")
      const row = document.createElement("div")
      row.className = "row"
      row.style.setProperty("--depth", String(branches.length - 1))

      const jump = document.createElement("button")
      jump.type = "button"
      jump.className = "jump"
      jump.dir = "auto"
      jump.textContent = heading.label
      const branchParent = branches.at(-1)!
      const entry: Entry = { ...heading, jump, parent: branchParent.entry }
      entries.push(entry)
      const branch = (headings[index + 1]?.level ?? 0) > heading.level
      if (branch) {
        const fold = document.createElement("button")
        fold.type = "button"
        fold.className = "fold"
        const chevron = document.createElement("span")
        chevron.setAttribute("aria-hidden", "true")
        chevron.textContent = "›"
        fold.append(chevron)
        entry.fold = fold
        const children = document.createElement("ol")
        entry.children = children
        children.id = `air-outline-branch-${index}`
        fold.setAttribute("aria-controls", children.id)
        setFold(entry, children, folded.has(heading.element))
        row.append(fold, jump)
        item.append(row, children)
        branchParent.list.append(item)
        branches.push({ level: heading.level, list: children, entry })
      } else {
        const space = document.createElement("span")
        space.className = "space"
        space.setAttribute("aria-hidden", "true")
        row.append(space, jump)
        item.append(row)
        branchParent.list.append(item)
      }
    }

    if (entries.length) {
      listScroller.replaceChildren(tree)
    } else {
      const empty = document.createElement("p")
      empty.className = "empty"
      empty.textContent = "当前页面没有可用标题"
      listScroller.replaceChildren(empty)
    }
    listScroller.scrollTop = position
    const selected = entries.find(entry => entry.element === selectedElement)
    clicked = selected && clicked ? { entry: selected, top: clicked.top } : undefined
    if (focusedEntry) {
      const replacement = entries.find(entry => entry.element === focusedEntry.element)
      const target = focus === focusedEntry.fold ? replacement?.fold : replacement?.jump
      // 标题被移动到收起的分支时，焦点留在面板的可用控件上。
      const focusTarget = target?.closest("[hidden]") ? dismiss : target ?? dismiss
      focusTarget.focus({ preventScroll: true })
    }
  }

  function highlight(): void {
    if (clicked && Math.abs(clicked.entry.element.getBoundingClientRect().top - clicked.top) < 1) {
      select(clicked.entry)
      return
    }
    clicked = undefined
    const threshold = (region?.scroller.getBoundingClientRect().top ?? 0) + (region ? 36 : 112)
    let current = entries[0]
    for (const entry of entries) {
      if (entry.element.getBoundingClientRect().top <= threshold) current = entry
    }
    select(current)
  }

  function schedule(refresh = false): void {
    contentChanged ||= refresh
    if (frame || signal.aborted) return
    frame = requestAnimationFrame(() => {
      frame = 0
      if (contentChanged) {
        contentChanged = false
        render(collectHeadings(region))
      }
      highlight()
    })
  }

  const observer = new MutationObserver(records => {
    if (records.some(record => record.target !== host)) schedule(true)
  })
  const layout = new ResizeObserver(() => schedule(true))
  const onScroll = () => schedule()
  const onResize = () => schedule(true)
  function switchSource(next: ReadingRegion | null): void {
    const focus = shadow.activeElement
    observer.disconnect()
    layout.disconnect()
    region?.scroller.removeEventListener("scroll", onScroll)
    region = next
    clicked = undefined

    if (host.matches(":popover-open")) host.hidePopover()
    if (next) {
      const existing = next.companion.querySelector("[data-air-outline]")
      if (existing && existing !== host) throw new Error("网页大纲已打开")
      host.removeAttribute("popover")
      host.dataset.reading = ""
      next.companion.append(host)
      next.scroller.addEventListener("scroll", onScroll, { passive: true, signal })
    } else {
      delete host.dataset.reading
      if (typeof host.showPopover === "function") host.popover = "manual"
      document.documentElement.append(host)
      if (host.popover === "manual") host.showPopover()
    }

    title.textContent = next ? "正文大纲" : "网页大纲"
    const root = next?.content ?? document.documentElement
    observer.observe(root, {
      childList: true, subtree: true, characterData: true, attributes: true,
      attributeFilter: ["class", "style", "hidden", "role", "aria-hidden", "aria-label", "aria-level", "inert", "open"],
    })
    layout.observe(root)
    listScroller.scrollTop = 0
    render(collectHeadings(next))
    highlight()
    if (focus) dismiss.focus({ preventScroll: true })
  }

  function remove(): void {
    const restoreFocus = Boolean(shadow.activeElement)
    observer.disconnect()
    layout.disconnect()
    cancelAnimationFrame(frame)
    host.remove()
    if (!restoreFocus) return
    const scope = region?.scroller.getRootNode()
    if (previousFocus instanceof HTMLElement && previousFocus.isConnected &&
        (!scope || previousFocus.getRootNode() === scope)) {
      previousFocus.focus({ preventScroll: true })
    } else {
      region?.scroller.focus({ preventScroll: true })
    }
  }

  try {
    let starting = true
    observeReadingRegion(next => {
      if (attached && !next) return close()
      try {
        switchSource(next)
      } catch {
        if (starting) throw new Error("无法打开网页大纲")
        close()
      }
    }, signal)
    starting = false
    if (signal.aborted) return
    signal.addEventListener("abort", remove, { once: true })
    dismiss.addEventListener("click", close, { signal })
    listScroller.addEventListener("click", event => {
      if (!(event.target instanceof Element)) return
      const button = event.target.closest("button")
      const entry = entries.find(row => row.jump === button || row.fold === button)
      if (!entry || !entry.element.isConnected) return
      if (button === entry.fold && entry.children) {
        setFold(entry, entry.children, !entry.children.hidden)
        highlight()
      } else {
        entry.element.scrollIntoView({ behavior: "instant", block: "start", inline: "nearest" })
        clicked = { entry, top: entry.element.getBoundingClientRect().top }
        select(entry)
      }
    }, { signal })
    window.addEventListener("keydown", event => {
      if (event.key !== "Escape" || event.isComposing || event.defaultPrevented) return
      const path = event.composedPath()
      if (!path.includes(host)) return
      event.preventDefault()
      event.stopImmediatePropagation()
      close()
    }, { capture: true, signal })
    window.addEventListener("scroll", onScroll, { passive: true, capture: true, signal })
    window.addEventListener("resize", onResize, { passive: true, signal })

    if (!attached) dismiss.focus({ preventScroll: true })
  } catch {
    remove()
    throw new Error("无法打开网页大纲")
  }
}
