// INPUT: 宿主提供的排版选项、取消信号和关闭回调，以及当前网页。
// OUTPUT: 独立阅读视图及可订阅的正文和滚动区域。
// POS: 浏览器 Air 阅读模式入口，供宿主独立打包和按需调用。
// PROTOCOL: 用户关闭交回宿主。取消时同步撤回共享区域、视图、原页滚动条样式和监听。

import { purple, darkAccent } from "../../ui/theme.mjs"
import {
  activeElement, closeButton, installStyle, publishReadingRegion,
} from "../../shared/reading"
import { extractArticle } from "./extract"

export type ReaderOptions = {
  font: string
  fontSize: number
  lineHeight: number
  width: number
  theme: "system" | "light" | "dark" | "paper"
}

const style = `
:host { all: initial !important; }
dialog {
  --surface: #fffeff;
  --foreground: #242423;
  --secondary: #676765;
  --line: #e2e2df;
  --tint: #f1f0f6;
  --link: ${purple};
  box-sizing: border-box;
  position: fixed;
  inset: 0;
  max-inline-size: none;
  max-block-size: none;
  inline-size: 100%;
  block-size: 100%;
  border: 0;
  margin: 0;
  padding: 0;
  overflow: hidden;
  background: var(--surface);
  color: var(--foreground);
  color-scheme: light;
  font: 15px/1.5 system-ui, sans-serif;
}
dialog::backdrop { background: var(--surface); }
dialog[data-theme="paper"] {
  --surface: #f7f1e4;
  --foreground: #352d22;
  --secondary: #685c4a;
  --line: #dbd0bd;
  --tint: #efe6d5;
  --link: ${purple};
}
dialog[data-theme="dark"] {
  color-scheme: dark;
  --surface: #1f1f20;
  --foreground: #efefec;
  --secondary: #b3b3af;
  --line: #404040;
  --tint: #302d39;
  --link: ${darkAccent};
}
@media (prefers-color-scheme: dark) {
  dialog[data-theme="system"] {
    color-scheme: dark;
    --surface: #1f1f20;
    --foreground: #efefec;
    --secondary: #b3b3af;
    --line: #404040;
    --tint: #302d39;
    --link: ${darkAccent};
  }
}
header {
  box-sizing: border-box;
  position: absolute;
  inset: 0 0 auto;
  block-size: 52px;
  padding-inline: clamp(16px, 3vw, 40px);
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 14px;
  color: var(--secondary);
}
.close {
  display: grid;
  place-items: center;
  box-sizing: border-box;
  inline-size: 36px;
  block-size: 36px;
  padding: 0;
  border: 0;
  border-radius: 9px;
  background: transparent;
  color: var(--secondary);
  font: 25px/1 system-ui, sans-serif;
  cursor: pointer;
}
.close:hover { background: var(--tint); color: var(--foreground); }
:focus-visible { outline: 2px solid var(--link); outline-offset: 2px; }
.scroll:focus-visible { outline: none; }
header:has(+ .scroll:focus-visible) { color: var(--foreground); }
.scroll {
  position: absolute;
  inset: 52px 0 0;
  overflow: auto;
  overscroll-behavior: contain;
  scrollbar-width: none;
  scroll-padding-block-start: 24px;
}
.scroll::-webkit-scrollbar { display: none; }
article {
  box-sizing: content-box;
  max-inline-size: var(--measure);
  margin-inline: auto;
  padding: clamp(28px, 6vw, 84px) clamp(18px, 5vw, 60px) 18vh;
  font: var(--size)/var(--leading) var(--font);
  overflow-wrap: anywhere;
}
article h1, article h2, article h3, article h4, article h5, article h6 {
  margin: 1.65em 0 .5em;
  line-height: 1.26;
  font-weight: 600;
}
article > h1 { margin: 0 0 .85em; font-size: clamp(1.55em, 3.7vw, 2em); }
h2 { font-size: 1.5em; }
h3 { font-size: 1.25em; }
h4, h5, h6 { font-size: 1.05em; }
p, ul, ol, dl, pre, figure, blockquote, .table { margin: 0 0 1.2em; }
li + li { margin-block-start: .23em; }
li :is(ul, ol, p) { margin-block-end: .35em; }
figcaption { color: var(--secondary); font-size: .88em; }
.image { max-inline-size: 100%; block-size: auto; vertical-align: middle; }
blockquote { border-inline-start: 2px solid var(--line); padding-inline-start: 1em; color: var(--secondary); }
a[href] { color: var(--link); text-decoration-thickness: .06em; text-underline-offset: .18em; }
pre, code, kbd, samp { font-family: ui-monospace, monospace; font-size: .88em; }
pre { padding: .85em 1em; overflow: auto; border-radius: 10px; background: var(--tint); }
pre code { font-size: inherit; }
:not(pre) > code { background: var(--tint); border-radius: 4px; padding-inline: .2em; }
hr { border: 0; border-block-start: 1px solid var(--line); margin: 2em 0; }
.table { overflow: auto; }
table { border-collapse: collapse; text-align: start; font-size: .91em; }
th, td { border: 1px solid var(--line); padding: .4em .7em; }
th { background: var(--tint); text-align: start; }
summary { cursor: pointer; }
.companion { display: contents; }
@media (min-width: 800px) {
  dialog:has(.companion > *) .scroll { inset-inline-end: 314px; }
}
@media (width < 800px) {
  dialog:modal {
    display: grid;
    grid-template-rows: 52px minmax(0, 1fr) auto;
  }
  header, .scroll { position: static; }
  .companion:has(> *) { display: block; padding: 6px 10px 10px; }
}
`

function range(value: number, low: number, high: number, fallback: number): number {
  return Number.isFinite(value) ? Math.max(low, Math.min(high, value)) : fallback
}

function fontFamily(font: string): string {
  if (!font || font === "system" || /[\u0000-\u001f\u007f]/.test(font)) return "system-ui, sans-serif"
  if (font === "serif" || font === "sans-serif") return font
  if (font === "LXGW Neo ZhiSong Screen") return '"LXGW Neo ZhiSong Screen", "Songti SC", "SimSun", serif'
  const name = font.replace(/["\\]/g, character => `\\${character}`)
  return `"${name}", system-ui, sans-serif`
}

export function openReader(options: ReaderOptions, signal: AbortSignal, close: () => void) {
  if (signal.aborted) return
  if (document.querySelector("[data-air-reader]")) throw new Error("阅读模式已打开")
  const { title, content, anchors, localLinks } = extractArticle()
  const previousFocus = activeElement()
  const pagePosition = { left: window.scrollX, top: window.scrollY }
  const host = document.createElement("div")
  host.dataset.airReader = ""
  const shadow = host.attachShadow({ mode: "open" })
  installStyle(shadow, style)

  const dialog = document.createElement("dialog")
  dialog.dir = "ltr"
  dialog.setAttribute("aria-labelledby", "air-reader-title")
  function applyTypography(next: ReaderOptions) {
    dialog.dataset.theme = next.theme
    dialog.style.setProperty("--font", fontFamily(next.font))
    dialog.style.setProperty("--size", `${range(next.fontSize, 14, 30, 18)}px`)
    dialog.style.setProperty("--leading", String(range(next.lineHeight, 1.4, 2.2, 1.75)))
    dialog.style.setProperty("--measure", `${range(next.width, 520, 960, 720)}px`)
  }
  applyTypography(options)

  const header = document.createElement("header")
  const label = document.createElement("span")
  label.textContent = "阅读模式"
  const dismiss = closeButton("关闭阅读模式")
  header.append(label, dismiss)

  const scroller = document.createElement("div")
  scroller.className = "scroll"
  scroller.tabIndex = 0
  scroller.setAttribute("aria-label", "阅读正文")
  const article = document.createElement("article")
  const heading = document.createElement("h1")
  heading.id = "air-reader-title"
  heading.textContent = title
  for (const [id, anchor] of anchors) {
    if (anchor.hasAttribute("data-air-article-title")) {
      anchors.set(id, heading)
      anchor.remove()
    }
  }
  if (content.dir) article.dir = content.dir
  if (content.lang) article.lang = content.lang
  article.append(heading, content)
  scroller.append(article)

  const companion = document.createElement("div")
  companion.className = "companion"
  dialog.append(header, scroller, companion)
  shadow.append(dialog)

  dismiss.addEventListener("click", close, { signal })
  dialog.addEventListener("cancel", event => {
    event.preventDefault()
    close()
  }, { signal })
  dialog.addEventListener("keydown", event => {
    if (event.key !== "Escape" || event.isComposing || event.defaultPrevented ||
        event.composedPath().includes(companion)) return
    event.preventDefault()
    event.stopPropagation()
    close()
  }, { signal })
  content.addEventListener("click", event => {
    if (event.defaultPrevented || event.button !== 0 || event.ctrlKey || event.metaKey ||
        event.altKey || event.shiftKey || !(event.target instanceof Element)) return
    const link = event.target.closest("a")
    if (!link) return
    const hash = localLinks.get(link)
    if (!hash) return
    let target = anchors.get(hash)
    if (!target) {
      try { target = anchors.get(decodeURIComponent(hash)) } catch { return }
    }
    if (!target) return
    event.preventDefault()
    target.scrollIntoView({ block: "start", behavior: "instant" })
  }, { signal })

  // 模态层占满网页后，宿主页面自身的视口滚动条仍可能露在最右侧。
  // 只撤回本次添加的样式表，保留页面在阅读期间追加的样式与滚动能力。
  const viewport = new CSSStyleSheet()
  viewport.replaceSync(`
    :root { scrollbar-width: none !important; scrollbar-gutter: auto !important; }
    :root::-webkit-scrollbar { display: none !important; }
  `)
  let withdraw: (() => void) | undefined
  const remove = () => {
    withdraw?.()
    dialog.close()
    host.remove()
    const index = document.adoptedStyleSheets.indexOf(viewport)
    if (index >= 0) document.adoptedStyleSheets.splice(index, 1)
    if (previousFocus instanceof HTMLElement && previousFocus.isConnected) {
      previousFocus.focus({ preventScroll: true })
    }
    if (window.scrollX !== pagePosition.left || window.scrollY !== pagePosition.top) {
      window.scrollTo({ ...pagePosition, behavior: "instant" })
    }
  }
  try {
    document.documentElement.append(host)
    dialog.showModal()
    document.adoptedStyleSheets.push(viewport)
    scroller.focus({ preventScroll: true })
    signal.addEventListener("abort", remove, { once: true })
    withdraw = publishReadingRegion({ content: article, scroller, companion })
    // 只更新当前视图，保留大纲折叠、焦点和阅读位置。
    return (next: ReaderOptions) => {
      const height = scroller.scrollHeight - scroller.clientHeight
      const position = height > 0 ? scroller.scrollTop / height : 0
      applyTypography(next)
      scroller.scrollTop = position * Math.max(0, scroller.scrollHeight - scroller.clientHeight)
    }
  } catch {
    signal.removeEventListener("abort", remove)
    remove()
    throw new Error("无法打开阅读模式")
  }
}
