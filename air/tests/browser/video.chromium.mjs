// [INPUT] 本机已有的 Playwright Chromium、FFmpeg 生成的虚构片段及内存测试页面。
// [OUTPUT] 视频重选、原生媒体状态及跨源用户手势的 Chromium 端到端证据。
// [POS] Agent B 可选的离线浏览器验收入口。
// [PROTOCOL] AIR_VIDEO_PLAYWRIGHT 指向本机模块，AIR_VIDEO_CHROMIUM 可指定已有引擎。拦截全部页面请求。

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";

const playwright = process.env.AIR_VIDEO_PLAYWRIGHT;
assert.ok(playwright, "请将 AIR_VIDEO_PLAYWRIGHT 指向本机已有的 Playwright 模块");
const { chromium } = createRequire(import.meta.url)(playwright);
const scratch = mkdtempSync(path.join(import.meta.dir, "video-scratch-"));
const modules = new Map();
const pageOrigin = "https://air-video.test";
const frameOrigin = "https://air-frame.test";
let context;

const html = `<!doctype html><meta charset="utf-8">
<style>
  body { margin: 0; }
  video { display: block; width: 560px; height: 315px; background: #345; }
  .small { width: 160px; height: 90px; }
  iframe { width: 620px; height: 370px; border: 0; }
</style>
<button id="pip">画中画</button><button id="fullscreen">全屏</button>
<main id="area"></main>
<script type="module">
  import { findVideo, videoScore } from "/shared.js";
  import { changeSpeed } from "/speed.js";
  import { togglePiP } from "/pip.js";
  const area = document.querySelector("#area");
  async function add(parent, id, className = "") {
    const video = document.createElement("video");
    Object.assign(video, { id, className, muted: true, playsInline: true });
    parent.append(video);
    const loaded = new Promise((resolve, reject) => {
      video.addEventListener("loadeddata", resolve, { once: true });
      video.addEventListener("error", () => reject(new Error("媒体夹具加载失败")), { once: true });
    });
    video.src = "/clip.webm";
    await loaded;
    return video;
  }
  async function runPiP(video = findVideo(), trusted = null) {
    document.body.removeAttribute("data-pip");
    const active = navigator.userActivation.isActive;
    try {
      if (!video) throw new Error("没有目标视频");
      const entered = await togglePiP(video);
      document.body.dataset.pip = JSON.stringify({ entered, active, trusted });
    } catch (error) {
      document.body.dataset.pip = JSON.stringify({ error: error.message, active, trusted });
    }
    if (location.pathname === "/auto") console.log("auto-result:" + document.body.dataset.pip);
    if (frameId) parent.postMessage({ frameId, pip: document.body.dataset.pip }, "*");
  }
  document.querySelector("#pip").onclick = event => {
    void runPiP(findVideo(), event.isTrusted);
  };
  document.querySelector("#fullscreen").onclick = () => {
    void document.querySelector("#full").requestFullscreen();
  };
  const frameId = new URLSearchParams(location.search).get("frame");
  window.addEventListener("message", event => {
    if (event.data === "fixture-pip") void runPiP();
  });
  window.fixture = { add, area, findVideo, videoScore, changeSpeed, runPiP };
  if (location.pathname === "/auto") {
    const video = await add(area, "auto-video");
    void runPiP(video);
  }
  if (frameId) {
    await add(area, "frame-video");
    parent.postMessage({ frameId, target: findVideo()?.id }, "*");
  }
</script>`;

async function load(target, url) {
  await target.goto(url);
  await target.waitForFunction(() => Boolean(window.fixture));
}

async function current(target) {
  return target.evaluate(() => {
    const video = fixture.findVideo();
    return video && { id: video.id, score: fixture.videoScore(video) };
  });
}

async function pipResult(target) {
  await target.waitForFunction(() => Boolean(document.body.dataset.pip));
  return target.evaluate(() => JSON.parse(document.body.dataset.pip));
}

try {
  for (const [name, source] of [
    ["shared", "../../src/browser/shared/video.ts"],
    ["speed", "../../src/browser/features/speed/index.ts"],
    ["pip", "../../src/browser/features/pip/index.ts"],
  ]) {
    const result = await Bun.build({ entrypoints: [path.resolve(import.meta.dir, source)], target: "browser" });
    assert.ok(result.success, `${name} 无法编译`);
    modules.set(`/${name}.js`, await result.outputs[0].text());
  }

  const clipFile = path.join(scratch, "clip.webm");
  execFileSync("ffmpeg", [
    "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=96x54:rate=12",
    "-t", "1", "-c:v", "libvpx", "-an", clipFile,
  ]);
  const clip = readFileSync(clipFile);

  context = await chromium.launchPersistentContext(path.join(scratch, "profile"), {
    channel: "chromium", executablePath: process.env.AIR_VIDEO_CHROMIUM,
    headless: true, viewport: { width: 1000, height: 740 },
    args: ["--host-resolver-rules=MAP * ~NOTFOUND"],
    env: { ...process.env, TMPDIR: scratch },
  });
  await context.route("**/*", async route => {
    const url = new URL(route.request().url());
    if (url.origin !== pageOrigin && url.origin !== frameOrigin) return route.abort();
    const module = modules.get(url.pathname);
    if (module) return route.fulfill({ contentType: "text/javascript", body: module });
    if (url.pathname === "/clip.webm") return route.fulfill({ contentType: "video/webm", body: clip });
    if (url.pathname === "/blocked") {
      return route.fulfill({ contentType: "text/html", body: html, headers: { "Permissions-Policy": "picture-in-picture=()" } });
    }
    return route.fulfill({ contentType: "text/html", body: html });
  });

  const page = context.pages()[0];
  const version = await (await context.newCDPSession(page)).send("Browser.getVersion");
  console.log(version.product);
  await load(page, pageOrigin);
  await page.evaluate(async () => {
    const blank = document.createElement("video");
    blank.id = "blank";
    const main = await fixture.add(fixture.area, "main");
    const secondary = await fixture.add(fixture.area, "secondary", "small");
    fixture.area.append(blank);
    await secondary.play();
    main.pause();
  });
  assert.equal((await current(page)).id, "main", "暂停主视频胜过播放中的缩略视频");
  await page.evaluate(() => {
    const cover = document.createElement("div");
    cover.id = "cover";
    const rect = document.querySelector("#main").getBoundingClientRect();
    cover.style.cssText = "position:fixed; background:white";
    Object.assign(cover.style, {
      left: rect.left + "px", top: rect.top + "px", width: rect.width + "px", height: rect.height + "px",
    });
    fixture.area.append(cover);
  });
  assert.equal((await current(page)).id, "secondary", "被覆盖的视频让位给未覆盖的视频");
  await page.evaluate(async () => {
    document.querySelector("#cover").remove();
    document.querySelector("#main").remove();
    document.querySelector("#secondary").style.visibility = "hidden";
    const host = document.createElement("section");
    const inner = document.createElement("section");
    fixture.area.append(host);
    host.attachShadow({ mode: "open" }).append(inner);
    const shadow = inner.attachShadow({ mode: "open" });
    const video = await fixture.add(shadow, "shadow");
    video.style.cssText = "display:block; width:560px; height:315px";
  });
  assert.equal((await current(page)).id, "shadow", "DOM 替换后选中嵌套开放影子根的视频");
  const pausedRates = await page.evaluate(async () => {
    const video = fixture.findVideo();
    const rates = ["increase", "decrease", "reset"].map(action => fixture.changeSpeed(video, action));
    const state = { rates, paused: video.paused, time: video.currentTime };
    fixture.changeSpeed(video, "increase");
    await video.play();
    return state;
  });
  assert.deepEqual(pausedRates, { rates: [1.5, 1, 1], paused: true, time: 0 });
  await page.waitForFunction(() => fixture.findVideo()?.ended);
  assert.equal((await current(page)).id, "shadow");
  const replay = await page.evaluate(async () => {
    const video = fixture.findVideo();
    await video.play();
    const result = { speed: video.playbackRate, ended: video.ended };
    video.pause();
    return result;
  });
  assert.deepEqual(replay, { speed: 1.5, ended: false });
  await page.evaluate(() => {
    const host = fixture.area.querySelector("section");
    host.style.opacity = "0";
  });
  assert.equal(await current(page), null, "继承自宿主的透明与无媒体节点均不可选");
  await page.evaluate(async () => {
    fixture.area.replaceChildren();
    const full = document.createElement("div");
    full.id = "full";
    fixture.area.append(full);
    const clip = document.createElement("div");
    clip.style.cssText = "overflow:hidden; width:400px; height:45px";
    fixture.area.append(clip);
    const clipped = await fixture.add(clip, "clipped");
    clipped.style.marginTop = "100px";
    const video = await fixture.add(full, "full-video", "small");
    video.style.width = "140px";
  });
  assert.equal((await current(page)).id, "full-video", "裁剪掉的视频不可选");
  await page.locator("#fullscreen").click();
  await page.waitForFunction(() => document.fullscreenElement?.id === "full");
  const full = await current(page);
  assert.equal(full.id, "full-video");
  assert.ok(full.score >= 90 && full.score < 100);
  await page.evaluate(() => document.exitFullscreen());
  console.log("通过：多视频、暂停、遮挡、重选、开放影子根、隐藏、裁剪、原生全屏、播完重放");

  const noGesture = await context.newPage();
  const autoResponse = noGesture.waitForEvent("console", { predicate: event => event.text().startsWith("auto-result:") });
  await noGesture.goto(pageOrigin + "/auto");
  const auto = JSON.parse((await autoResponse).text().slice("auto-result:".length));
  assert.deepEqual(auto, {
    error: "请在视频所在页面直接操作以进入画中画。", active: false, trusted: null,
  });
  await noGesture.close();

  await load(page, pageOrigin + "/blocked");
  await page.evaluate(() => fixture.add(fixture.area, "blocked"));
  await page.locator("#pip").click();
  assert.match((await pipResult(page)).error, /禁止画中画/);

  await load(page, pageOrigin);
  await page.evaluate(async () => {
    const host = document.createElement("section");
    fixture.area.append(host);
    const shadow = host.attachShadow({ mode: "open" });
    const video = await fixture.add(shadow, "pip-shadow");
    video.style.cssText = "display:block; width:560px; height:315px";
    video.disablePictureInPicture = true;
  });
  await page.locator("#pip").click();
  assert.match((await pipResult(page)).error, /此视频已禁用画中画/);
  await page.evaluate(() => {
    fixture.findVideo().disablePictureInPicture = false;
    delete document.body.dataset.pip;
  });
  await page.locator("#pip").click();
  assert.deepEqual(await pipResult(page), { entered: true, active: true, trusted: true });
  await page.evaluate(async () => {
    await fixture.add(fixture.area, "competitor");
    const host = fixture.area.querySelector("section");
    host.style.display = "none";
    delete document.body.dataset.pip;
  });
  assert.deepEqual(await current(page), { id: "pip-shadow", score: 100 });
  await page.locator("#pip").click();
  assert.deepEqual(await pipResult(page), { entered: false, active: true, trusted: true });
  assert.equal((await current(page)).id, "competitor");
  console.log("通过：无手势、Permissions Policy、视频禁用、开放影子根原生画中画进入／退出与回读");

  await load(page, pageOrigin);
  await page.evaluate(({ pageOrigin, frameOrigin }) => {
    const status = document.body.dataset;
    window.addEventListener("message", ({ data }) => {
      if (!data.frameId) return;
      if (data.target) status[data.frameId + "Target"] = data.target;
      if (data.pip) status[data.frameId + "PiP"] = data.pip;
    });
    for (const [id, origin] of [["same", pageOrigin], ["cross", frameOrigin]]) {
      const frame = document.createElement("iframe");
      frame.id = id;
      frame.src = origin + "/sub?frame=" + id;
      frame.allow = "picture-in-picture";
      fixture.area.append(frame);
      const button = document.createElement("button");
      button.id = "to-" + id;
      button.textContent = "转交 " + id;
      button.onclick = () => frame.contentWindow.postMessage("fixture-pip", origin);
      document.body.prepend(button);
    }
  }, { pageOrigin, frameOrigin });
  // Playwright 的 evaluate 会模拟用户激活，跨源帧在父页消息之前不运行任何求值。
  await page.waitForFunction(() => document.body.dataset.sameTarget === "frame-video"
    && document.body.dataset.crossTarget === "frame-video");
  assert.equal(await current(page), null, "父页不读取子帧视频");

  async function frameResult(id) {
    const result = await page.waitForFunction(id => document.body.dataset[id + "PiP"], id);
    return JSON.parse(await result.jsonValue());
  }
  await page.locator("#to-cross").click();
  assert.deepEqual(await frameResult("cross"), {
    error: "请在视频所在页面直接操作以进入画中画。", active: false, trusted: null,
  });
  await page.locator("#to-same").click();
  assert.deepEqual(await frameResult("same"), { entered: true, active: true, trusted: null });
  await page.evaluate(() => { delete document.body.dataset.samePiP; });
  await page.frameLocator("#same").locator("#pip").click();
  assert.equal((await frameResult("same")).entered, false);
  await page.evaluate(() => { delete document.body.dataset.crossPiP; });
  await page.frameLocator("#cross").locator("#pip").click();
  assert.deepEqual(await frameResult("cross"), { entered: true, active: true, trusted: true });
  console.log("通过：同源帧消息收到手势，跨源帧消息只收到动作，跨源帧内真实点击可进入画中画");
} finally {
  try {
    await context?.close();
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}
