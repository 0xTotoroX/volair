// INPUT: 当前页面可见的 DOM。
// OUTPUT: 提取后的标题及脱离原 DOM 的安全正文副本。
// POS: 阅读模式独有的内容判定和节点重建。
// PROTOCOL: 只创建明确支持的节点，图片只复制原页已经载入的像素，不写入网络地址。

import { headingLevel, headingSelector, peripheralContent, visible } from "../../shared/reading"

const landmarks = "article,main,[role~='main'],[role~='article']"
const noise = [
  peripheralContent, "script", "style", "noscript", "template", "iframe", "object", "embed", "svg", "math",
  "button", "input", "select", "textarea", "audio", "video", "canvas", "menu", "[contenteditable]:not([contenteditable='false'])", "[role~='textbox']",
  "[hidden]", "[aria-hidden='true']", "[inert]", "[role~='button']", "[role~='menu']", "[role~='toolbar']",
].join(",")
const noiseName = /(?:^|[\s_-])(?:advert(?:isement)?s?|ads|breadcrumb[s]?|comments?|newsletter|related|share|social)(?:$|[\s_-])/i
const evidenceSelector = `p,pre,li,blockquote,td,th,dd,div,section,${landmarks}`
const disjointEvidence = "p,pre,li,blockquote,td,th,dd"
const safeTags = new Set((
  "h1 h2 h3 h4 h5 h6 p div section a picture figure figcaption blockquote q cite pre code kbd samp var " +
  "ul ol li dl dt dd table caption colgroup col thead tbody tfoot tr th td strong b em i u s del ins mark small sub sup " +
  "abbr time span bdi bdo ruby rt rp br wbr hr details summary"
).split(" "))
const flatten = new Set(["DIV", "SECTION", "HEADER", "ARTICLE", "MAIN"])
const normalize = (text: string) => text.replace(/\s+/g, " ").trim()

function ignored(element: Element): boolean {
  return element.namespaceURI !== "http://www.w3.org/1999/xhtml" ||
    element.matches(noise) ||
    noiseName.test(`${element.id} ${element.getAttribute("class") ?? ""}`)
}

function safeURL(raw: string | null, base: string): URL | null {
  if (!raw?.trim()) return null
  try {
    const url = new URL(raw, base)
    return (url.protocol === "https:" || url.protocol === "http:") && !url.username && !url.password ? url : null
  } catch {
    return null
  }
}

type Candidate = { score: number; text: number }

function contentRoot(body: HTMLElement): HTMLElement | null {
  const candidates = new Map<HTMLElement, Candidate>()
  const usable = new WeakMap<Element, boolean>()
  function allowed(element: Element): boolean {
    const cached = usable.get(element)
    if (cached !== undefined) return cached
    const style = getComputedStyle(element)
    const parent = element.parentElement
    const result = !ignored(element) && style.display !== "none" && style.opacity !== "0" && style.position !== "fixed" &&
      (!parent || parent === body || allowed(parent))
    usable.set(element, result)
    return result
  }

  for (const block of body.querySelectorAll<HTMLElement>(evidenceSelector)) {
    const proseBlock = block.matches(disjointEvidence)
    if (block.parentElement?.closest(disjointEvidence)) continue
    if (!allowed(block)) continue
    const directText = Array.from(block.childNodes, node => {
      if (node.nodeType === Node.TEXT_NODE) return node.textContent
      return node instanceof HTMLElement && node.matches("span,b,strong,i,em,code,small") &&
        !node.querySelector(disjointEvidence) && !ignored(node) ? node.textContent : ""
    }).join("")
    const allText = proseBlock ? block.innerText : directText
    const length = normalize(allText).length
    if (length < 12 || !visible(block)) continue

    let linked = 0
    if (proseBlock) {
      for (const link of block.querySelectorAll("a")) linked += normalize(link.textContent ?? "").length
    }
    const linkRatio = Math.min(1, linked / length)
    const text = length * (1 - linkRatio)
    const weight = block.matches("li,td,th,dd") ? 0.65 : 1
    const punctuation = (allText.match(/[。！？.!?]/g) ?? []).length
    const score = (Math.min(text, 1400) + Math.min(punctuation, 20) * 5) * weight * (1 - linkRatio)
    if (score <= 0) continue

    let ancestor: HTMLElement | null = proseBlock ? block.parentElement : block
    let discount = 1
    while (ancestor) {
      const candidate = candidates.get(ancestor) ?? { score: 0, text: 0 }
      candidate.score += score * discount
      candidate.text += text
      candidates.set(ancestor, candidate)
      if (ancestor === body) break
      ancestor = ancestor.parentElement
      discount *= 0.84
    }
  }

  let best: HTMLElement | null = null
  let bestScore = 0
  for (const [element, value] of candidates) {
    const semantic = element.matches(landmarks)
    if (value.text < (semantic ? 32 : 75)) continue
    const weight = semantic ? (element.matches("article,[role~='article']") ? 1.55 : 1.30)
      : element === body ? 0.65 : 1
    const score = value.score * weight
    if (score > bestScore) {
      best = element
      bestScore = score
    }
  }
  return best
}

type ReaderContent = {
  title: string
  content: HTMLElement
  anchors: Map<string, HTMLElement>
  localLinks: Map<HTMLAnchorElement, string>
}

export function extractArticle(): ReaderContent {
  const source = document.body && contentRoot(document.body)
  if (!source) throw new Error("未找到可阅读的正文")

  const titleNode = Array.from(source.querySelectorAll(headingSelector)).find(element =>
    headingLevel(element) === 1 && visible(element) && normalize(element.textContent ?? "") &&
    !element.closest(noise),
  )
  const title = normalize(titleNode?.textContent || document.title) || "网页正文"
  const content = document.createElement("div")
  const anchors = new Map<string, HTMLElement>()
  const localLinks = new Map<HTMLAnchorElement, string>()
  const base = document.baseURI
  const page = new URL(location.href)
  page.hash = ""
  let visited = 0
  let proseLength = 0
  let imageBudget = 16_000_000

  function copyImage(image: HTMLImageElement, parent: HTMLElement): void {
    const alt = image.alt.trim()
    if (image.complete && image.naturalWidth && image.naturalHeight) {
      const scale = Math.min(1, 2048 / image.naturalWidth, 2048 / image.naturalHeight)
      const width = Math.max(1, Math.round(image.naturalWidth * scale))
      const height = Math.max(1, Math.round(image.naturalHeight * scale))
      if (width * height <= imageBudget) {
        const snapshot = document.createElement("canvas")
        snapshot.className = "image"
        snapshot.width = width
        snapshot.height = height
        const context = snapshot.getContext("2d")
        if (context) {
          try {
            // 只绘制页面现有图像，跨源图像沿用浏览器的像素读取限制。
            context.drawImage(image, 0, 0, width, height)
            if (alt) {
              snapshot.setAttribute("role", "img")
              snapshot.setAttribute("aria-label", alt)
            } else {
              snapshot.setAttribute("aria-hidden", "true")
            }
            imageBudget -= width * height
            parent.append(snapshot)
            trackAnchor(image, snapshot)
            return
          } catch {
            // 图像状态可能在复制前失效，此时保留替代文字。
          }
        }
      }
    }
    if (alt) parent.append(document.createTextNode(alt))
  }

  function trackAnchor(original: Element, rebuilt: HTMLElement): void {
    if (original.id && !anchors.has(original.id)) anchors.set(original.id, rebuilt)
  }

  function copy(node: Node, parent: HTMLElement, depth: number): void {
    if (++visited > 80_000 || depth > 120) throw new Error("网页正文太复杂，无法打开阅读模式")
    if (node.nodeType === Node.TEXT_NODE) {
      const text = node.textContent ?? ""
      parent.append(document.createTextNode(text))
      proseLength += normalize(text).length
      return
    }
    if (!(node instanceof HTMLElement) || ignored(node)) return
    const style = getComputedStyle(node)
    if (style.display === "none" || style.contentVisibility === "hidden" ||
        style.visibility !== "visible" || style.opacity === "0" || style.position === "fixed") return
    if (node instanceof HTMLImageElement) {
      copyImage(node, parent)
      return
    }
    if (node === titleNode) {
      // 标题所在位置保留给正文内指向篇名的链接。
      const marker = document.createElement("span")
      marker.dataset.airArticleTitle = ""
      parent.append(marker)
      trackAnchor(node, marker)
      return
    }

    const inferredHeading = node.matches(headingSelector)
    let tag = inferredHeading ? `h${headingLevel(node)}` : node.localName
    if (!safeTags.has(tag)) tag = style.display === "inline" ? "span" : "div"
    if (tag === "picture") tag = "span"

    const rebuilt = document.createElement(tag)
    const dir = node.getAttribute("dir")
    if (dir === "ltr" || dir === "rtl" || dir === "auto") rebuilt.dir = dir
    if (node.lang) rebuilt.lang = node.lang

    if (rebuilt instanceof HTMLAnchorElement) {
      const raw = node.getAttribute("href")
      const url = safeURL(raw, base)
      if (url) {
        rebuilt.href = url.href
        rebuilt.rel = "noopener noreferrer"
        const hash = url.hash
        url.hash = ""
        if (hash && url.href === page.href) localLinks.set(rebuilt, hash.slice(1))
      }
    }

    if (rebuilt instanceof HTMLTableCellElement && node instanceof HTMLTableCellElement) {
      rebuilt.colSpan = node.colSpan
      rebuilt.rowSpan = node.rowSpan
      if (["row", "col", "rowgroup", "colgroup"].includes(node.scope)) rebuilt.scope = node.scope
    }
    if (rebuilt instanceof HTMLTableColElement && node instanceof HTMLTableColElement) rebuilt.span = node.span
    if (rebuilt instanceof HTMLOListElement && node instanceof HTMLOListElement) {
      if (node.hasAttribute("start")) rebuilt.start = node.start
      rebuilt.reversed = node.reversed
    }
    if (rebuilt instanceof HTMLLIElement && node instanceof HTMLLIElement && node.hasAttribute("value")) {
      rebuilt.value = node.value
    }
    if (rebuilt instanceof HTMLDetailsElement && node instanceof HTMLDetailsElement) rebuilt.open = node.open

    for (const child of node.childNodes) copy(child, rebuilt, depth + 1)

    if (rebuilt instanceof HTMLTableElement) {
      const scroll = document.createElement("div")
      scroll.className = "table"
      scroll.tabIndex = 0
      scroll.setAttribute("role", "region")
      scroll.setAttribute("aria-label", normalize(rebuilt.caption?.textContent ?? "") || "表格")
      scroll.append(rebuilt)
      parent.append(scroll)
    } else if (rebuilt instanceof HTMLPreElement) {
      rebuilt.tabIndex = 0
      parent.append(rebuilt)
    } else if (flatten.has(node.tagName) && rebuilt.localName === "div" && !node.id && !dir && !node.lang) {
      while (rebuilt.firstChild) parent.append(rebuilt.firstChild)
      return
    } else {
      parent.append(rebuilt)
    }
    trackAnchor(node, rebuilt)
  }

  for (const child of source.childNodes) copy(child, content, 0)
  if (proseLength < 24) throw new Error("未找到可阅读的正文")
  if (source.lang) content.lang = source.lang
  const direction = source.closest("[dir]")?.getAttribute("dir")
  if (direction === "ltr" || direction === "rtl" || direction === "auto") content.dir = direction
  return { title, content, anchors, localLinks }
}
