// INPUT: 两个独立打包的浏览器模块、本机 Chromium 和合成网页。
// OUTPUT: 隔离环境中的提取、主题、订阅、焦点、跳转与取消断言。
// POS: 浏览器阅读和大纲的离线集成用例，运行 bun test air/browser-reading.test.ts。
// PROTOCOL: 使用一次性浏览器资料目录、回环调试连接和回环服务，退出后清理。

import { afterAll, beforeAll, expect, test } from "bun:test"
import { spawn, type ChildProcess } from "node:child_process"
import { tmpdir } from "node:os"
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises"
import { join } from "node:path"

type Reply = { id: number; error?: { message: string }; result: any }
const chrome = process.env.AIR_TEST_CHROMIUM ||
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

const prose = "山地步道从河谷缓慢上升。沿途经过开阔的草坡和阴凉的树林，天气晴朗时可以望见对面的山脊。请在渡河前检查桥面和水位。"
const article = `
  <header><h2>站点菜单</h2><button id="origin">原页按钮</button></header>
  <nav><h2>站点导航</h2></nav>
  <main><article>
    <h1 id="top">山间步道笔记</h1><p>${prose}</p>
    <div hidden><h2>隐藏章节</h2><p>隐藏内容</p></div>
    <h2 id="first">路线</h2><p>${prose}</p>
    <h4 id="second">渡河</h4>${`<p>${prose}</p>`.repeat(9)}
    <h2 id="last">返程</h2>${`<p>${prose}</p>`.repeat(9)}
    <p><a id="safe" href="/more" ping="/beacon" onpointerover="throw 1">安全链接</a>
    <a id="bad" href="javascript:void(0)">危险链接</a><a href="#top">返回篇名</a></p>
    <pre><code>const elevation = 250;
  return elevation;</code></pre>
    <ol start="3"><li>补水</li><li>下山</li></ol>
    <table><caption>路程</caption><tr><th scope="col">地点</th></tr>
      <tr><td colspan="2">山口</td></tr></table>
    <figure><img src="/map.png" alt="步道图"><figcaption>河谷与林线</figcaption></figure>
    <p><img src="https://outside.invalid/tracker.png" alt="图像替代文字" loading="lazy"></p>
    <form><input value="合成隐私值"><button>提交</button></form>
    <aside><h2>相关链接</h2><p>${prose}</p></aside>
  </article></main>
  <footer><h2>页脚</h2></footer>`
const css = `html { scroll-behavior: smooth; }
  body { margin: 0; font: 16px/1.8 system-ui; }
  header, nav, main, footer { width: 540px; margin: auto; }
  article h2 { margin-top: 120px; }
  body > footer { padding-bottom: 720px; }
  [data-air-reader], [data-air-outline] { color: magenta !important; }`
const png = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aR3sAAAAASUVORK5CYII=",
  "base64",
)

let folder = ""
let processHandle: ChildProcess | undefined
let server: ReturnType<typeof Bun.serve> | undefined
let sequence = 0
let session = ""
let socket: WebSocket | undefined
let executionContext = 0
let reader: string
let outline: string
let requests: string[] = []
const replies = new Map<number, (reply: Reply) => void>()

function call(method: string, params: object = {}, target = session): Promise<any> {
  const id = ++sequence
  return new Promise((resolve, reject) => {
    const deadline = setTimeout(() => {
      replies.delete(id)
      reject(new Error(`Chromium 超时: ${method}`))
    }, 4000)
    replies.set(id, reply => {
      clearTimeout(deadline)
      if (reply.error) reject(new Error(reply.error.message))
      else resolve(reply.result)
    })
    socket!.send(JSON.stringify({ id, method, params, ...(target ? { sessionId: target } : {}) }))
  })
}

async function evaluate<T>(expression: string, isolated = true): Promise<T> {
  const reply = await call("Runtime.evaluate", {
    expression, awaitPromise: true, returnByValue: true,
    ...(isolated ? { contextId: executionContext } : {}),
  })
  if (reply.exceptionDetails) {
    throw new Error(reply.exceptionDetails.exception?.description ?? reply.exceptionDetails.text)
  }
  return reply.result.value as T
}

async function bundle(entry: "reader" | "outline"): Promise<string> {
  const wrapper = join(folder, `${entry}.ts`)
  const feature = join(import.meta.dir, `src/browser/features/${entry}/index.ts`)
  const name = entry === "reader" ? "openReader" : "openOutline"
  await writeFile(wrapper, `import { ${name} } from ${JSON.stringify(feature)}; globalThis.${name} = ${name};`)
  const output = await Bun.build({ entrypoints: [wrapper], format: "iife", target: "browser" })
  if (!output.success) throw new Error(output.logs.join("\n"))
  return output.outputs[0].text()
}

beforeAll(async () => {
  folder = await mkdtemp(join(tmpdir(), "air-reading-"))
  const bundles = await Promise.all([bundle("reader"), bundle("outline")])
  reader = bundles[0]
  outline = bundles[1]
  server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    fetch(request) {
      const pathname = new URL(request.url).pathname
      requests.push(pathname)
      if (pathname === "/map.png") return new Response(png, { headers: { "Content-Type": "image/png" } })
      if (pathname === "/style.css") return new Response(css, { headers: { "Content-Type": "text/css" } })
      return new Response(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <link rel="stylesheet" href="/style.css"><title>虚构步道记录</title><body>${
          pathname === "/empty" ? '<button id="origin">原页按钮</button>' : article
        }</body>`, { headers: {
        "Content-Type": "text/html; charset=utf-8",
        "Content-Security-Policy": "default-src 'none'; style-src 'self'; img-src 'self'",
      } })
    },
  })
  const profile = join(folder, "profile")
  processHandle = spawn(chrome, [
    "--headless", `--user-data-dir=${profile}`, "--remote-debugging-port=0", "--remote-debugging-address=127.0.0.1",
    "--disable-background-networking", "--disable-component-update", "--disable-extensions",
    "--disable-sync", "--no-first-run", "--no-default-browser-check", "--no-proxy-server",
    "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", "about:blank",
  ], { stdio: "ignore" })
  let launchError: Error | undefined
  processHandle.on("error", error => { launchError = error })
  const deadline = Date.now() + 4000
  let debugAddress = ""
  while (!debugAddress) {
    if (launchError) throw launchError
    if (Date.now() >= deadline || processHandle.exitCode !== null) throw new Error("无法启动隔离 Chromium")
    const listing = await readFile(join(profile, "DevToolsActivePort"), "utf8").catch(() => "")
    const [port, path] = listing.trim().split("\n")
    if (port && path) debugAddress = `ws://127.0.0.1:${port}${path}`
    else await Bun.sleep(20)
  }
  socket = new WebSocket(debugAddress)
  await new Promise<void>((resolve, reject) => {
    socket!.addEventListener("open", () => resolve(), { once: true })
    socket!.addEventListener("error", () => reject(new Error("无法连接隔离 Chromium")), { once: true })
  })
  socket.addEventListener("message", event => {
    const reply = JSON.parse(event.data) as Reply
    const waiter = replies.get(reply.id)
    replies.delete(reply.id)
    waiter?.(reply)
  })
  const { targetId } = await call("Target.createTarget", { url: "about:blank" })
  const attached = await call("Target.attachToTarget", { targetId, flatten: true })
  session = attached.sessionId
}, 10000)

afterAll(async () => {
  socket?.close()
  if (processHandle && processHandle.exitCode === null && processHandle.pid) {
    const ended = new Promise<void>(resolve => processHandle!.once("exit", () => resolve()))
    const child = processHandle
    const limit = setTimeout(() => {
      if (child.exitCode === null && !child.signalCode) child.kill("SIGKILL")
    }, 4000)
    try {
      child.kill()
      await ended
    } finally {
      clearTimeout(limit)
    }
  }
  server?.stop(true)
  if (folder) await rm(folder, { recursive: true, force: true, maxRetries: 3 })
}, 10000)

async function load(path = "/"): Promise<void> {
  await call("Page.navigate", { url: new URL(path, server!.url).href })
  const deadline = Date.now() + 3500
  while (!await evaluate(`location.pathname === ${JSON.stringify(path)} && document.readyState === "complete"`, false)) {
    if (Date.now() >= deadline) throw new Error("测试页加载超时")
    await Bun.sleep(20)
  }
  const { frameTree } = await call("Page.getFrameTree")
  const context = await call("Page.createIsolatedWorld", { frameId: frameTree.frame.id, worldName: "air-test" })
  executionContext = context.executionContextId
  await evaluate(reader)
  await evaluate(outline)
  await evaluate(`
    globalThis.reader = null
    globalThis.outline = null
    globalThis.startReader = (theme = "paper") => {
      const state = reader = new AbortController()
      openReader({ font: "LXGW Neo ZhiSong Screen", fontSize: 20, lineHeight: 1.85, width: 810, theme },
        state.signal, () => state.abort())
    }
    globalThis.startOutline = () => {
      const state = outline = new AbortController()
      openOutline(state.signal, () => state.abort())
    }
    globalThis.readerRoot = () => document.querySelector("[data-air-reader]")?.shadowRoot
    globalThis.outlineRoot = () => (readerRoot()?.querySelector("[data-air-outline]") ??
      document.querySelector("[data-air-outline]"))?.shadowRoot
    globalThis.rows = () => [...outlineRoot().querySelectorAll(".jump")].map(row => row.textContent)
    globalThis.activeRow = () => outlineRoot().querySelector("[aria-current]")?.textContent
    globalThis.escape = (target, extra = {}) => target.dispatchEvent(new KeyboardEvent("keydown",
      { key: "Escape", bubbles: true, composed: true, cancelable: true, ...extra }))
    globalThis.frames = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
    void 0
  `)
}

test("阅读模式安全重建可见正文，应用设置并独立恢复原页", async () => {
  await load("/article")
  const imageRequests = requests.filter(request => request === "/map.png").length
  const initial = await evaluate(`
    document.querySelector("#origin").focus()
    window.scrollTo({ top: 160, behavior: "instant" })
    startReader()
    const root = readerRoot()
    const view = root.querySelector("article")
    ;({
      dialog: root.querySelector("dialog").matches(":modal"),
      title: view.querySelector("h1").textContent,
      headings: [...view.querySelectorAll("h2,h4")].map(node => node.textContent),
      style: [getComputedStyle(view).fontFamily, getComputedStyle(view).fontSize,
        getComputedStyle(view).lineHeight, getComputedStyle(view).maxInlineSize,
        getComputedStyle(root.querySelector("dialog")).backgroundColor],
      dangerous: view.querySelector('form, input, script, [onpointerover], [ping], [href^="javascript:"]') !== null,
      unsafeLink: [...view.querySelectorAll("a")].find(link => link.textContent === "危险链接").hasAttribute("href"),
      safeLink: new URL(view.querySelector("a").href).pathname,
      image: view.querySelector('[role="img"]').getAttribute("aria-label"),
      images: view.querySelectorAll('[role="img"]').length,
      sources: view.querySelectorAll("[src]").length,
      alt: view.textContent.includes("图像替代文字"),
      colSpan: view.querySelector("td").colSpan,
      list: view.querySelector("ol").start,
      code: view.querySelector("code").textContent,
      outline: Boolean(outlineRoot()),
    })
  `)
  expect(initial).toEqual({
    dialog: true, title: "山间步道笔记", headings: ["路线", "渡河", "返程"],
    style: ['"LXGW Neo ZhiSong Screen", "Songti SC", SimSun, serif', "20px", "37px", "810px", "rgb(247, 241, 228)"],
    dangerous: false, unsafeLink: false, safeLink: "/more", image: "步道图", images: 1, sources: 0, alt: true,
    colSpan: 2, list: 3, code: "const elevation = 250;\n  return elevation;", outline: false,
  })
  expect(await evaluate(`
    readerRoot().querySelector(".scroll").scrollTop = 1400
    readerRoot().querySelector('a[href$="#top"]').click()
    readerRoot().querySelector(".scroll").scrollTop < 100
  `)).toBe(true)
  expect(await evaluate(`
    const scroll = readerRoot().querySelector(".scroll")
    escape(scroll, { isComposing: true })
    Boolean(readerRoot())
  `)).toBe(true)
  expect(await evaluate(`
    readerRoot().querySelector(".close").click()
    ;[Boolean(readerRoot()), document.activeElement.id, window.scrollY, Boolean(document.querySelector("form"))]
  `)).toEqual([false, "origin", 160, true])
  expect(await evaluate(`
    startReader("light")
    const color = getComputedStyle(readerRoot().querySelector("dialog")).colorScheme
    reader.abort()
    color
  `)).toBe("light")
  expect(requests).not.toContain("/beacon")
  expect(requests.filter(request => request === "/map.png")).toHaveLength(imageRequests)
})

test("网页大纲可独立折叠、跳转、跟踪原页滚动和动态标题", async () => {
  await load("/outline")
  expect(await evaluate(`
    document.querySelector("#origin").focus()
    startOutline()
    rows()
  `)).toEqual(["山间步道笔记", "路线", "渡河", "返程"])
  expect(await evaluate(`
    const root = outlineRoot()
    const fold = root.querySelectorAll(".fold")[1]
    fold.click()
    const hidden = root.getElementById(fold.getAttribute("aria-controls")).hidden
    fold.click()
    const target = [...root.querySelectorAll(".jump")].find(button => button.textContent === "渡河")
    target.click()
    const current = activeRow()
    fold.click()
    ;[hidden, current, activeRow(), document.querySelector("#second").getBoundingClientRect().top < 10]
  `)).toEqual([true, "渡河", "路线", true])
  expect(await evaluate(`
    (async () => {
      document.querySelector("#last").scrollIntoView({ behavior: "instant" })
      await frames()
      const before = activeRow()
      const target = document.querySelector("#last")
      target.textContent = "返程路线"
      const heading = document.createElement("h3")
      heading.textContent = "新章节"
      target.after(heading)
      await frames()
      return [before, rows()]
    })()
  `)).toEqual(["返程", ["山间步道笔记", "路线", "渡河", "返程路线", "新章节"]])
  expect(await evaluate(`
    escape(outlineRoot().querySelector(".close"))
    ;[Boolean(outlineRoot()), document.activeElement.id, Boolean(readerRoot())]
  `)).toEqual([false, "origin", false])
})

test("分开打包后双向衔接，两个关闭顺序各自保留另一视图", async () => {
  await call("Emulation.setDeviceMetricsOverride", { width: 920, height: 700, deviceScaleFactor: 1, mobile: false })
  await load("/combined")
  expect(await evaluate(`
    startOutline()
    startReader("dark")
    const root = outlineRoot()
    const button = [...root.querySelectorAll(".jump")].find(row => row.textContent === "渡河")
    button.click()
    ;[root.querySelector("strong").textContent, activeRow(),
      readerRoot().querySelector(".scroll").scrollTop > 0, window.scrollY,
      getComputedStyle(readerRoot().querySelector("dialog")).backgroundColor,
      getComputedStyle(root.querySelector("nav")).backgroundColor,
      getComputedStyle(root.querySelector("nav")).boxShadow,
      getComputedStyle(button).boxShadow, getComputedStyle(button).backgroundColor,
      readerRoot().querySelector(".scroll").getBoundingClientRect().right <
        root.querySelector("nav").getBoundingClientRect().left]
  `)).toEqual(["正文大纲", "渡河", true, 0, "rgb(31, 31, 32)",
    "rgba(0, 0, 0, 0)", "none", "none", "rgba(0, 0, 0, 0)", true])
  expect(await evaluate(`
    escape(readerRoot().querySelector(".scroll"))
    ;[Boolean(readerRoot()), rows(), outlineRoot().querySelector("strong").textContent]
  `)).toEqual([false, ["山间步道笔记", "路线", "渡河", "返程"], "网页大纲"])
  await evaluate(`
    startReader()
    outlineRoot().querySelector(".close").focus()
  `)
  const esc = { key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 }
  await call("Input.dispatchKeyEvent", { type: "keyDown", ...esc })
  await call("Input.dispatchKeyEvent", { type: "keyUp", ...esc })
  expect(await evaluate(`
    [Boolean(readerRoot()), Boolean(outlineRoot()), readerRoot().activeElement?.className]
  `)).toEqual([true, false, "scroll"])
  expect(await evaluate(`
    startOutline()
    outlineRoot().querySelector(".close").click()
    reader.abort()
    ;[Boolean(readerRoot()), Boolean(outlineRoot())]
  `)).toEqual([false, false])
})

test("空正文失败时大纲保持可用，窄窗下跟随系统暗色", async () => {
  await call("Emulation.setDeviceMetricsOverride", { width: 360, height: 580, deviceScaleFactor: 1, mobile: false })
  await call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "dark" }] })
  await load("/empty")
  expect(await evaluate(`
    startOutline()
    let failure
    try { startReader("system") } catch (error) { failure = error.message }
    const root = outlineRoot()
    const nav = root.querySelector("nav")
    const rect = nav.getBoundingClientRect()
    ;[failure, root.querySelector(".empty").textContent, getComputedStyle(nav).colorScheme,
      rect.left >= 0 && rect.right <= innerWidth && rect.bottom <= innerHeight]
  `)).toEqual(["未找到可阅读的正文", "当前页面没有可用标题", "dark", true])
  expect(await evaluate(`
    (async () => {
      const main = document.createElement("div")
      const h = document.createElement("div")
      h.setAttribute("role", "heading")
      h.setAttribute("aria-level", "4")
      h.textContent = "后加载章节"
      const p = document.createElement("p")
      p.textContent = ${JSON.stringify(prose.repeat(2))}
      main.append(h, p)
      document.body.append(main)
      await frames()
      startReader("system")
      const view = readerRoot().querySelector("dialog")
      return [rows(), getComputedStyle(view).colorScheme, view.querySelector("h4")?.textContent,
        readerRoot().querySelector(".scroll").getBoundingClientRect().bottom <
          outlineRoot().querySelector("nav").getBoundingClientRect().top]
    })()
  `)).toEqual([["虚构步道记录", "后加载章节"], "dark", "后加载章节", true])
})
