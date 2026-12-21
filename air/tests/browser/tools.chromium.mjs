// [INPUT] 已构建的浏览器 Air、测试 Chromium、合成文章、图片与离线视频。
// [OUTPUT] Manifest V3 弹窗、设置、后台和网页脚本联合验收。
// [POS] 本机测试用独立资料目录，仅给临时副本授予虚构域名的访问权。
// [PROTOCOL] 不在用户浏览器中运行。测试页面没有外部流量，退出即关闭测试实例。
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {createRequire} from "node:module";
import {fileURLToPath} from "node:url";

const {chromium} = createRequire(import.meta.url)(process.env.AIR_VIDEO_PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../../build/browser/", import.meta.url));
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "air-browser-"));
const ext = path.join(temp, "air");
const origin = "https://air-tools.test";
const second = "https://air-media.test";
const unrelated = "https://air-frame.test";
const shotDir = process.env.AIR_TEST_SHOTS;
const clipFile = path.join(temp,"clip.webm");
const paragraph = "<p>从山脊上看去，海面被风吹出一道一道的银线。小径翻过一片松林，沿着崖壁慢慢降到海边。</p>";
const article = '<!doctype html><html lang="zh-CN"><meta charset="UTF-8"><title>海岸漫行</title>' +
  '<style>body{margin:28px auto;width:min(90%,640px);font:18px/1.8 system-ui}h2{margin-top:3em}</style>' +
  '<main><article><h1>海岸漫行</h1>' +
  '<p>天没亮，渔船已经把海湾划开了。码头边卖早餐的小店刚刚开门，老板从蒸笼里夹出两只包子，用纸袋包好了递给我。</p>' +
  '<p>我问去灯塔要走多久。他想了想，说，顺着潮水往回走，等太阳照到你左边肩膀的时候，就到了。</p>' +
  '<h2>小径的起点</h2><p>旧船厂后面有一段石阶，地上落满松针。转过弯，村里的声音一下子远了，只剩下鞋底偶尔踩碎一颗空松果的脆响。</p>' +
  '<h3>沿溪而上</h3><p>溪水在脚下绕了一个圈，钻进一堆灰白的石头。隔着一层薄雾，能听见山下的浪声，却还看不见海。</p>' +
  paragraph.repeat(4) + '<h2>远处的灯塔</h2>' + paragraph.repeat(7) +
  '<h2>回到港湾</h2>' + paragraph.repeat(5) + '</article></main></html>';
const video = '<!doctype html><title>Video</title><video src="/clip.webm" muted loop controls width=480 height=270></video>' +
  '<input aria-label="文字"><div contenteditable=true>Editor</div>';
const images = '<!doctype html><style>img{width:150px;height:90px}body{margin:60px}</style>' +
  '<a href="#original"><img src="/one.svg" alt="海岸"></a><img src="/two.svg" alt="岛屿">';
const errors = [];
let context, web, options, worker, base;

function monitor(page) {
  page.on("pageerror", err => errors.push(err.message));
  page.setDefaultTimeout(12000);
}

async function shot(name, page = web) {
  if (shotDir) {
    fs.mkdirSync(shotDir,{recursive:true});
    await page.screenshot({path:path.join(shotDir, name + ".png")});
  }
}

async function until(predicate, name) {
  const end = Date.now()+12000;
  while (Date.now()<end) {
    if (await predicate()) return;
    await new Promise(resolve=>setTimeout(resolve,35));
  }
  throw Error("未观察到 " + name);
}

// 面板只在当前网页的隔离环境内可见。读取控件位置后使用浏览器鼠标，
// 不给产品开放测试入口，也不从网页脚本模拟点击。
async function panelItem(selector = ".panel") {
  return worker.evaluate(async selector => {
    const [tab] = await chrome.tabs.query({active:true,lastFocusedWindow:true});
    const [frame] = await chrome.scripting.executeScript({
      target:{tabId:tab.id}, args:[selector],
      func: selector => {
        const reader = document.querySelector("[data-air-reader]")?.shadowRoot;
        const parent = reader?.querySelector("dialog") ?? document;
        const host = parent.querySelector("[data-air-panel]");
        if (!host) return null;
        const root = chrome.dom.openOrClosedShadowRoot(host);
        const item = root?.querySelector(selector);
        if (!item || !item.getClientRects().length) return null;
        const style = getComputedStyle(item);
        const rect = item.getBoundingClientRect();
        return {text:item.innerText, pressed:item.getAttribute("aria-pressed"), disabled:item.disabled, width:rect.width,
          count:root.querySelectorAll(selector).length, x:rect.x+rect.width/2, y:rect.y+rect.height/2,
          radius:[style.borderTopLeftRadius,style.borderTopRightRadius,style.borderBottomRightRadius,style.borderBottomLeftRadius],
          corners:[[rect.left+1,rect.top+1],[rect.right-1,rect.top+1],[rect.left+1,rect.bottom-1],[rect.right-1,rect.bottom-1]]
            .map(([x,y])=>parent.getRootNode().elementFromPoint(x,y)===host)};
      },
    });
    return frame.result;
  },selector);
}
async function targetWindow() { return (await panelItem())?.text ?? ""; }
async function waitPanel(selector) {
  await until(async()=>!!await panelItem(selector),selector);
}
async function closePopup() {
  if (!await panelItem()) return;
  await web.keyboard.press("Escape");
  await until(async()=>!await panelItem(),"收起面板");
}
async function triggerPopup() {
  await worker.evaluate(async()=>{
    const [tab]=await chrome.tabs.query({active:true,lastFocusedWindow:true});
    await chrome.scripting.executeScript({target:{tabId:tab.id},files:["popup.js"]});
  });
}
async function openPopup() {
  await web.bringToFront();
  await closePopup();
  await triggerPopup();
  await waitPanel("#tools > *");
  const panel = await panelItem();
  assert.equal(panel.count,1);
  assert.deepEqual(panel.radius,Array(4).fill("20px"));
  assert.deepEqual(panel.corners,Array(4).fill(false));
  assert.equal(await panelItem(".shortcut, kbd"),null);
  assert.doesNotMatch(panel.text,/⌃|⇧|⌥|⌘|Ctrl|Shift|Numpad/);
  assert.equal(await web.evaluate(()=>document.querySelector("[data-air-panel]")?.shadowRoot ?? null),null);
}
async function clickPopup(selector) {
  await until(async()=>{ const item = await panelItem(selector); return item && !item.disabled; },selector);
  const btn = await panelItem(selector);
  assert.equal(btn.count,1,selector + " · " + await targetWindow());
  await web.mouse.click(btn.x,btn.y);
}
async function toggle(id) {
  await openPopup();
  await clickPopup('[data-tool="'+id+'"]');
  if (id !== "image-preview") await until(async()=>!await panelItem(),"工具执行后收起面板");
}

async function set(id, on) {
  await options.bringToFront();
  await options.goto(base+"options.html#modules");
  const sw = options.locator('[data-tool="'+id+'"] input');
  await sw.setChecked(on);
  await until(async()=>await options.evaluate(async ([id,on])=>{
    const key = "air.tools."+id+".v1";
    return (await chrome.storage.local.get(key))[key]?.enabled === on;
  },[id,on]),"保存 "+id);
  await options.waitForFunction(()=>!document.querySelector("input:disabled"));
  assert.equal(await options.locator("#notice").isVisible(),false,await options.locator("#notice").textContent());
}

async function rate(value) {
  await web.waitForFunction(v=>document.querySelector("video")?.playbackRate===v,value);
}

// 第三个域的框架暂停时，主视频和另一域的嵌入视频都应可操作。测试不依赖固定的耗时阈值。
async function slowSibling(embedded) {
  await web.goto(origin+(embedded ? "/embed" : "/video"));
  const target = embedded ? web.frames().find(f=>f.url()===second+"/video") : web;
  await target.waitForFunction(()=>document.querySelector("video").readyState>1);
  await web.evaluate(url=>new Promise(resolve=>{
    const frame = document.createElement("iframe");
    frame.onload=()=>resolve(true);
    frame.src=url;
    document.body.append(frame);
  }),unrelated+"/blank");
  const frame=web.frames().find(f=>f.url()===unrelated+"/blank");
  const client=await context.newCDPSession(frame);
  try {
    await client.send("Debugger.enable");
    let paused=false;
    client.once("Debugger.paused",()=>{ paused=true; });
    await client.send("Debugger.pause");
    await until(()=>paused,"无关框架停止响应");
    await openPopup();
    await waitPanel('[data-action="2"]');
    assert.equal(await panelItem(".retry"),null);
    await clickPopup('[data-action="2"]');
    await target.waitForFunction(()=>document.querySelector("video").playbackRate===2);
    await waitPanel('[data-action="2"][aria-pressed="true"]');
    await clickPopup('[data-action="reset"]');
    await target.waitForFunction(()=>document.querySelector("video").playbackRate===1);
    await closePopup();
  } finally {
    await client.send("Debugger.disable").catch(()=>{});
    await client.detach();
  }
}

async function setup() {
  fs.cpSync(root,ext,{recursive:true});
  const file = path.join(ext,"manifest.json");
  const manifest = JSON.parse(fs.readFileSync(file,"utf8"));
  assert.equal(manifest.host_permissions,undefined);
  assert.equal(manifest.content_scripts,undefined);
  assert.deepEqual(manifest.permissions.sort(),["activeTab","favicon","scripting","storage"]);
  // 模拟测试用户已授予的访问范围，脚本和页面保持发行构建的原始字节。
  manifest.host_permissions = [origin+"/*",second+"/*",unrelated+"/*"];
  fs.writeFileSync(file,JSON.stringify(manifest));
  execFileSync("ffmpeg",["-loglevel","error","-f","lavfi","-i","testsrc2=size=320x180:rate=12","-t","3","-c:v","libvpx","-an",clipFile]);
  const clip = fs.readFileSync(clipFile);
  context = await chromium.launchPersistentContext(path.join(temp,"profile"),{
    headless:true, channel:"chromium", executablePath:process.env.AIR_VIDEO_CHROMIUM,
    args:["--disable-extensions-except="+ext,"--load-extension="+ext,"--no-first-run","--disable-sync",
      "--host-resolver-rules=MAP * ~NOTFOUND","--disable-background-networking"],
    viewport:{width:1140,height:760},env:{...process.env,TMPDIR:temp},
  });
  context.setDefaultTimeout(7000);
  context.on("page",monitor);
  await context.route(/^https?:/,async route=>{
    const url = new URL(route.request().url());
    if (![origin,second,unrelated].includes(url.origin)) return route.abort();
    if (url.pathname==="/clip.webm") {
      // Chromium 对不支持分段请求的模拟响应只开放 [0,0]，无法验证真实的进度拖动。
      const range = /^bytes=(\d+)-(\d*)$/.exec(route.request().headers().range ?? "");
      const start = range ? Number(range[1]) : 0;
      const end = Math.min(clip.length-1,range?.[2] ? Number(range[2]) : clip.length-1);
      if (start > end) return route.fulfill({status:416,headers:{"content-range":"bytes */"+clip.length}});
      return route.fulfill({contentType:"video/webm", status:range ? 206 : 200,
        headers:{"accept-ranges":"bytes",...(range ? {"content-range":`bytes ${start}-${end}/${clip.length}`} : {})},
        body:clip.subarray(start,end+1)});
    }
    if (url.pathname.endsWith(".svg")) return route.fulfill({contentType:"image/svg+xml",
      body:'<svg xmlns="http://www.w3.org/2000/svg" width="900" height="540"><rect width="900" height="540" fill="'+(url.pathname==="/one.svg"?"#358880":"#bb6d48")+'"/></svg>'});
    const body = {
      "/video":video, "/images":images,
      "/shadow":'<!doctype html><div id="holder"></div><script>document.querySelector("#holder").attachShadow({mode:"open"}).innerHTML='+JSON.stringify(video)+'</script>',
      "/blank":"<!doctype html><title>空白</title><p>无正文</p>",
      "/embed":'<!doctype html><iframe width=650 height=390 src="'+second+'/video"></iframe>',
    }[url.pathname] ?? article;
    return route.fulfill({contentType:"text/html; charset=utf-8",body});
  });
  worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
  base = worker.url().split("background.js")[0];
  web = context.pages()[0];
  monitor(web);
  await web.goto(origin+"/article");
  options = await context.newPage();
  await options.goto(base+"options.html");
  await options.waitForSelector(".line");
  console.log("已启动隔离扩展");
}

async function test() {
  assert.equal(await options.locator("[data-tool]").count(),5);
  assert.equal(await options.locator("input:checked").count(),0);
  assert.equal(await options.locator("[data-tool] p").count(),0);
  await shot("settings",options);
  await openPopup();
  assert.ok(await panelItem('main[aria-label="选择网页工具"]'));
  await shot("popup-first");
  await web.emulateMedia({colorScheme:"dark"});
  await shot("popup-first-dark");
  assert.doesNotMatch(await targetWindow(),/先试用/);
  assert.equal(await panelItem(".finish"),null);
  await clickPopup('input[aria-label="网页大纲"]');
  await waitPanel(".finish");
  await shot("popup-selected");
  await clickPopup(".finish");
  await waitPanel('button[aria-label="开启网页大纲"]');
  await clickPopup('button[aria-label="选择工具"]');
  await clickPopup('input[aria-label="网页大纲"]');
  await until(async()=>!await panelItem(".finish"),"关闭最后一个工具");
  await triggerPopup();
  await until(async()=>!await panelItem(),"再次激活同一面板应关闭");
  await web.emulateMedia({colorScheme:"light"});
  for (const id of ["reader","outline","speed","pip","image-preview"]) await set(id,true);
  await shot("settings-enabled",options);
  await options.goto(base+"options.html#font");
  await options.locator("select").last().selectOption("paper");
  await options.waitForSelector(".preview[data-theme=paper]");
  await shot("typography",options);
  await options.goto(base+"options.html#keys");
  await options.waitForSelector(".keycap");
  await shot("keys",options);
  await options.locator(".keycap").first().click();
  await options.keyboard.press("Numpad2");
  await options.getByText("此按键不可用或已被其他倍速操作占用").waitFor();
  await options.keyboard.press("Numpad7");
  await options.getByText("Numpad7").waitFor();
  await options.getByText("恢复默认键位").click();
  await options.getByText("Numpad8").waitFor();
  assert.deepEqual(await options.evaluate(()=>chrome.scripting.getRegisteredContentScripts()),[]);
  console.log("通过 · 未开启自动操作时没有常驻网页脚本");
  const viewportBefore = await web.evaluate(() => {
    window.scrollTo({top:175,behavior:"instant"});
    return [window.scrollY,getComputedStyle(document.documentElement).scrollbarWidth,document.adoptedStyleSheets.length];
  });
  const reading = web.locator("[data-air-reader]");
  const chapter = reading.locator("[data-air-outline]");
  const bodyScroll = reading.locator(".scroll");
  await toggle("reader");
  await chapter.locator(".jump").first().waitFor();
  assert.equal(await chapter.count(),1);
  assert.equal(await bodyScroll.evaluate(el=>el.getRootNode().activeElement === el),true);
  for (const selector of ["html","[data-air-reader] .scroll","[data-air-reader] [data-air-outline] .scroller"]) {
    assert.equal(await web.locator(selector).evaluate(el=>getComputedStyle(el).scrollbarWidth),"none");
  }
  await web.keyboard.press("PageDown");
  await until(async()=>await bodyScroll.evaluate(el=>el.scrollTop)>0,"大纲自动出现时仍可用键盘滚动正文");
  await chapter.locator(".close").click();
  await chapter.waitFor({state:"detached"});
  assert.equal(await reading.count(),1);
  await web.keyboard.press("Escape");
  await reading.waitFor({state:"detached"});
  await toggle("reader");
  await chapter.locator(".jump").first().waitFor();
  await web.keyboard.press("Escape");
  await reading.waitFor({state:"detached"});
  assert.equal(await web.locator("[data-air-outline]").count(),0);
  assert.deepEqual(await web.evaluate(()=>[
    window.scrollY,getComputedStyle(document.documentElement).scrollbarWidth,document.adoptedStyleSheets.length,
  ]),viewportBefore);
  await set("outline",false);
  await toggle("reader");
  await reading.locator("dialog").waitFor();
  assert.equal(await chapter.count(),0);
  await web.keyboard.press("Escape");
  await reading.waitFor({state:"detached"});
  await set("outline",true);
  await web.evaluate(()=>window.scrollTo({top:0,behavior:"instant"}));
  console.log("通过 · 阅读默认显示大纲、手动收起、再次进入、停用保护、隐藏滚动条与原页恢复");
  await toggle("outline");
  await web.waitForSelector("[data-air-outline] nav");
  await web.evaluate(() => {
    const field=document.createElement("input");
    field.addEventListener("keydown",event => { if(event.key==="Escape") field.value="handled"; });
    document.body.prepend(field);
    field.focus();
  });
  await web.keyboard.press("Escape");
  assert.equal(await web.locator("input").inputValue(),"handled");
  assert.equal(await web.locator("[data-air-outline]").count(),1);
  await toggle("reader");
  await web.waitForSelector("[data-air-reader] dialog[data-theme=paper] [data-air-outline] nav");
  assert.equal(await web.locator("[data-air-outline]").count(),1);
  await web.waitForSelector("[data-air-outline] [aria-current]");
  assert.deepEqual(await web.locator("[data-air-outline] [aria-current]").evaluate(el=>{
    const style=getComputedStyle(el);
    const card=getComputedStyle(el.closest("nav"));
    return [style.backgroundColor,style.boxShadow,card.boxShadow,card.borderLeftWidth];
  }),["rgba(0, 0, 0, 0)","none","none","0px"]);
  await shot("reading-outline");
  await options.evaluate(async () => {
    const key = "air.tools.reader.v1";
    const settings = (await chrome.storage.local.get(key))[key];
    await chrome.storage.local.set({[key]: {...settings, theme: "light"}});
  });
  await web.waitForSelector("[data-air-reader] dialog[data-theme=light]");
  await shot("reading-light");
  await web.locator("[data-air-outline] .jump",{hasText:"远处的灯塔"}).click();
  assert.ok(await web.locator("[data-air-reader] .scroll").evaluate(el=>el.scrollTop)>100);
  await options.bringToFront();
  await options.goto(base+"options.html#font");
  await options.locator("select").last().selectOption("dark");
  await web.waitForSelector("[data-air-reader] dialog[data-theme=dark] [data-air-outline] nav");
  assert.ok(await web.locator("[data-air-reader] .scroll").evaluate(el=>el.scrollTop)>100);
  await shot("reading-dark");
  await set("reader",false);
  await web.waitForSelector("[data-air-reader]",{state:"detached"});
  await web.waitForSelector("[data-air-outline] nav");
  await set("outline",false);
  await web.waitForSelector("[data-air-outline]",{state:"detached"});
  await set("reader",true);
  await set("outline",true);
  const cycles = await options.evaluate(async () => {
    const [target] = await chrome.tabs.query({url:"https://air-tools.test/article"});
    const [result] = await chrome.scripting.executeScript({
      target:{tabId:target.id},
      func: async () => {
        const tools=globalThis.__volairAir;
        for (let i=0; i<50; i++) {
          for (const name of ["outline","reader","reader","outline"]) await tools.commands[name]("toggle");
          if (document.querySelector("[data-air-reader],[data-air-outline]") || Object.keys(tools.active).length) return i;
        }
        return 50;
      },
    });
    return result.result;
  });
  assert.equal(cycles,50);
  console.log("通过 · 50 次阅读与大纲开关未遗留界面或活动状态");
  await web.goto(origin+"/blank");
  await openPopup();
  await waitPanel('[data-tool="reader"][aria-pressed]');
  assert.equal(await panelItem(".finish"),null);
  assert.doesNotMatch(await targetWindow(),/本站自动运行/);
  assert.equal(await panelItem("#media .retry"),null);
  await clickPopup('[data-tool="reader"]');
  await until(async()=> (await targetWindow())?.includes("未找到可阅读"),"提取失败提示");
  assert.equal(await web.locator("[data-air-outline]").count(),0);
  await closePopup();
  console.log("通过 · 原网页大纲、阅读正文、章节跳转、跨页关闭与提取失败");
  await web.goto(origin+"/video");
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await web.keyboard.press("Numpad8");
  await rate(1);
  await openPopup();
  await waitPanel('[data-action="increase"]');
  await shot("popup-video");
  await web.emulateMedia({colorScheme:"dark"});
  await shot("popup-video-dark");
  await clickPopup('[data-action="2"]');
  await rate(2);
  await waitPanel('[data-action="2"][aria-pressed="true"]');
  assert.equal((await panelItem('[data-action="reset"]')).text,"2×");
  await clickPopup('[data-action="1"]');
  await rate(1);
  await clickPopup('[data-action="increase"]');
  await rate(1.5);
  await until(async()=> (await targetWindow())?.includes("1.5×"),"倍速读数");
  await clickPopup('[data-action="reset"]');
  await rate(1);
  await closePopup();
  await toggle("pip");
  await web.waitForFunction(()=>!!document.pictureInPictureElement);
  assert.equal(await web.evaluate(()=>!!window.documentPictureInPicture?.window),false);
  await openPopup();
  const timeline = '.picture input[aria-label="播放进度"]';
  await waitPanel(timeline);
  await shot("popup-picture");
  const slider = await panelItem(timeline);
  await web.mouse.move(slider.x-slider.width*.27,slider.y);
  await web.mouse.down();
  await web.mouse.move(slider.x+slider.width*.2,slider.y,{steps:6});
  assert.equal(await web.locator("video").evaluate(v=>v.currentTime),0);
  await web.mouse.up();
  await web.waitForFunction(()=>document.querySelector("video").currentTime>1.9);
  const after = await web.locator("video").evaluate(v=>[v.paused,v.playbackRate,v.muted,v.currentTime]);
  assert.deepEqual(after.slice(0,3),[true,1,true]);
  assert.ok(after[3] < 2.25);
  await clickPopup('.picture button[aria-label="取消静音"]');
  await web.waitForFunction(()=>!document.querySelector("video").muted);
  await clickPopup('.picture button[aria-label="静音"]');
  await web.waitForFunction(()=>document.querySelector("video").muted);
  const volume = await panelItem('.picture input[aria-label="音量"]');
  await web.mouse.click(volume.x,volume.y);
  await web.waitForFunction(()=>{
    const v = document.querySelector("video");
    return !v.muted && Math.abs(v.volume-.5)<.04;
  });
  await clickPopup('.picture button[aria-label="播放"]');
  await web.waitForFunction(()=>!document.querySelector("video").paused);
  await web.mouse.move(slider.x,slider.y);
  await web.mouse.down();
  await web.mouse.move(slider.x-slider.width*.23,slider.y,{steps:5});
  await until(async()=> (await panelItem(".picture span")).text.startsWith("0:00"),"拖动中时间预览");
  await web.mouse.up();
  await web.waitForFunction(()=>{
    const v = document.querySelector("video");
    return v.currentTime>.6 && v.currentTime<1.4 && !v.paused;
  });
  await clickPopup('.picture button[aria-label="暂停"]');
  // 暂停可能早于本次拖动的 seeked。等媒体实际定位完毕，再严格核对退出前后的进度。
  await web.waitForFunction(()=>{
    const v=document.querySelector("video");
    return v.paused && !v.seeking && v.readyState>=HTMLMediaElement.HAVE_CURRENT_DATA;
  });
  const pausedAt = await web.locator("video").evaluate(v=>v.currentTime);
  await closePopup();
  await toggle("pip");
  await web.waitForFunction(()=>!document.pictureInPictureElement);
  assert.equal(await web.locator("video").evaluate(v=>v.currentTime),pausedAt);
  await openPopup();
  await waitPanel('[data-tool="pip"]');
  assert.equal(await panelItem(".picture"),null);
  await closePopup();
  await web.goto(origin+"/shadow");
  await web.locator("video").evaluate(v => v.play());
  await toggle("pip");
  await until(async()=>web.locator("video").evaluate(v=>v.getRootNode().pictureInPictureElement===v),"影子根画中画");
  await openPopup();
  await waitPanel('[data-tool="pip"]');
  assert.equal((await panelItem('[data-tool="pip"]')).pressed,"true");
  await waitPanel(timeline);
  await closePopup();
  await set("pip",false);
  await until(async()=>web.locator("video").evaluate(v=>!v.getRootNode().pictureInPictureElement),"关模块退出画中画");
  await set("pip",true);
  await web.goto(origin+"/video");
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  console.log("通过 · 暂停调速、原生画中画、拖动进度、静音、影子 DOM 的回读与关闭");
  await options.bringToFront();
  await options.goto(base+"options.html?site="+encodeURIComponent(origin+"/*")+"#sites");
  await options.locator('[data-scope="speed"] input').first().check();
  await until(async()=> await options.evaluate(async()=> (await chrome.scripting.getRegisteredContentScripts()).some(e=>e.id==="air-speed")),"注册调速");
  await options.waitForFunction(()=>!document.querySelector("input:disabled"));
  assert.equal(await options.locator("#notice").isVisible(),false,await options.locator("#notice").textContent());
  await shot("sites",options);
  await web.bringToFront();
  await web.keyboard.press("Numpad8"); await rate(1.5);
  await web.keyboard.press("Numpad8"); await rate(2);
  const readIcon = () => worker.evaluate(async () => {
    const [tab] = await chrome.tabs.query({active:true,lastFocusedWindow:true});
    const id = {tabId:tab.id};
    if (await chrome.action.getBadgeText(id)) throw Error("倍速覆盖了工具栏图标");
    return chrome.action.getTitle(id);
  });
  await until(async()=>await readIcon()==="Air · 2×","工具栏显示快捷键调速结果");
  await web.locator("video").evaluate(video => { video.playbackRate = 1.25; });
  await until(async()=>await readIcon()==="Air · 1.25×","跟随播放器实际倍速");
  await web.locator("video").evaluate(video => { video.playbackRate = 2; });
  await web.keyboard.press("Numpad2"); await rate(1.5);
  await web.keyboard.press("Numpad5"); await rate(1);
  await web.locator("input").focus();
  await web.keyboard.press("Numpad8");
  await rate(1);
  await web.locator("input").evaluate(e=>e.blur());
  await web.reload();
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await web.keyboard.press("Numpad8"); await rate(1.5);
  await web.keyboard.press("Digit8"); await rate(1.5);
  await web.keyboard.press("Numpad4"); await rate(1.5);
  assert.equal(await web.locator("video").evaluate(v=>v.currentTime),0);
  await web.keyboard.down("Numpad8");
  await web.keyboard.down("Numpad8");
  await web.keyboard.up("Numpad8");
  await rate(2);
  await web.locator("video").evaluate(v=>v.replaceWith(v.cloneNode(true)));
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await rate(2);
  await web.locator("video").evaluate(v=>{ v.playbackRate=1; v.src="/clip.webm?next"; v.load(); });
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await rate(2);
  await web.locator("video").evaluate(async v=>{
    v.addEventListener("playing",()=>{v.playbackRate=1;},{once:true});
    await v.play();
  });
  await rate(2);
  await web.locator("video").evaluate(v=>v.pause());
  await web.reload();
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await rate(2);
  await web.keyboard.press("Numpad2"); await rate(1.5);
  await set("speed",false);
  await web.bringToFront();
  await web.keyboard.press("Numpad8"); await rate(1.5);
  await until(async()=>await readIcon()==="Air · 网页工具","停用后移除倍速读数");
  assert.deepEqual(await options.evaluate(()=>chrome.scripting.getRegisteredContentScripts()),[]);
  console.log("通过 · 快捷键、输入框、按住去重、换节点、原播放器换源、刷新沿用倍速和停用清理");
  const speed = {enabled:true,sites:[second+"/*"]};
  const writeKeys = config => options.evaluate(async value=>{
    await chrome.storage.local.set({"air.tools.speed.v1":value});
    return chrome.runtime.sendMessage({type:"air.sync"});
  },config);
  const both = {...speed,sites:[origin+"/*",second+"/*"]};
  assert.equal(await writeKeys(both),true);
  await web.goto(second+"/video");
  await rate(1.5);
  await openPopup();
  await clickPopup('[data-action="1.75"]');
  await rate(1.75);
  await closePopup();
  await web.goto(origin+"/video");
  await rate(1.75);
  // 测试驱动默认让每个标签都认为自己有焦点。恢复真实的焦点切换，模拟两个同时可见的窗口。
  const client = await context.newCDPSession(web);
  await client.send("Emulation.setFocusEmulationEnabled",{enabled:false});
  const other = await context.newPage();
  try {
    await other.goto(second+"/video");
    await other.bringToFront();
    await other.waitForFunction(()=>document.querySelector("video")?.playbackRate===1.75);
    await other.keyboard.press("Numpad8");
    await other.waitForFunction(()=>document.querySelector("video").playbackRate===2.25);
    await until(async()=>await options.evaluate(async()=> (await chrome.storage.local.get("air.speed.rate.v1"))["air.speed.rate.v1"]===2.25),"另一页已写入");
    assert.equal(await web.locator("video").evaluate(v=>v.playbackRate),1.75);
    await web.bringToFront();
    await rate(2.25);
  } finally {
    await other.close();
    await client.detach();
  }
  await web.keyboard.press("Numpad5"); await rate(1);
  await until(async()=>await options.evaluate(async()=> (await chrome.storage.local.get("air.speed.rate.v1"))["air.speed.rate.v1"]===1),"原速写入本机");
  await web.goto(second+"/video");
  await web.waitForFunction(()=>document.querySelector("video").readyState>1);
  await rate(1);
  console.log("通过 · 跨站沿用快捷键及面板倍速、主动重置原速");
  await slowSibling(false);
  await slowSibling(true);
  console.log("通过 · 无关框架暂停时主视频和嵌入视频仍可检测、调速和重置");
  assert.equal(await writeKeys(speed),true);
  await web.goto(origin+"/embed");
  const child = web.frameLocator("iframe");
  await child.locator("video").evaluate(v=>v.play());
  await child.locator("body").evaluate(el=>{el.tabIndex=0;el.focus()});
  await web.keyboard.press("Numpad8");
  assert.equal(await child.locator("video").evaluate(v=>v.playbackRate),1);
  assert.equal(await writeKeys({...speed,sites:[origin+"/*",second+"/*"]}),true);
  await web.keyboard.press("Numpad8");
  await until(async()=>child.locator("video").evaluate(v=>v.playbackRate===1.5),"跨域帧分别授权");
  assert.equal(await writeKeys({...speed,sites:[origin+"/*",second+"/*"],excluded:[origin+"/*"]}),true);
  await web.keyboard.press("Numpad8");
  assert.equal(await child.locator("video").evaluate(v=>v.playbackRate),1.5);
  await set("speed",false);
  console.log("通过 · 按键监听同时尊重顶层网页和嵌入播放器的授权");
  await web.goto(origin+"/images");
  await toggle("image-preview");
  await waitPanel('[data-tool="image-preview"][aria-pressed="true"]');
  await closePopup();
  await web.locator("img").first().hover();
  await web.waitForSelector("[data-air-preview]");
  await shot("hover");
  await web.mouse.move(500,500);
  await web.waitForSelector("[data-air-preview]",{state:"detached"});
  await web.locator("img").first().hover();
  await web.locator("img").last().hover();
  await web.waitForSelector("[data-air-preview]");
  assert.equal(await web.locator("[data-air-preview]").count(),1);
  await web.locator("img").last().evaluate(el=>el.remove());
  await web.waitForSelector("[data-air-preview]",{state:"detached"});
  await web.locator("img").first().hover();
  await web.waitForSelector("[data-air-preview]");
  await web.keyboard.press("Escape");
  await web.waitForSelector("[data-air-preview]",{state:"detached"});
  await web.mouse.move(500,500);
  await web.locator("img").first().hover();
  await web.waitForSelector("[data-air-preview]");
  await web.locator("img").first().click();
  await web.waitForURL(origin+"/images#original");
  await web.mouse.move(500,500);
  await web.locator("img").first().hover();
  await web.waitForSelector("[data-air-preview]");
  await set("image-preview",false);
  await web.waitForSelector("[data-air-preview]",{state:"detached"});
  console.log("通过 · 图片预览、移开关闭、快速换图和跨页面停用");
  await set("image-preview",true);
  await options.goto(base+"options.html?site="+encodeURIComponent(origin+"/*")+"#sites");
  await options.locator('[data-scope="image-preview"] input').first().check();
  await options.waitForFunction(()=>!document.querySelector("input:disabled"));
  await options.getByRole("switch",{name:"仅按住 Alt 或 ⌥ 时预览"}).check();
  await options.waitForFunction(()=>!document.querySelector("input:disabled"));
  await web.bringToFront();
  await web.reload();
  await web.locator("img").first().hover();
  await web.keyboard.down("Alt");
  await web.waitForSelector("[data-air-preview]");
  await web.keyboard.up("Alt");
  await web.waitForSelector("[data-air-preview]",{state:"detached"});
  await set("image-preview",false);
  await options.setViewportSize({width:360,height:744});
  await options.emulateMedia({colorScheme:"dark"});
  await shot("narrow-dark",options);
  assert.ok(await options.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  assert.deepEqual(errors,[]);
  await web.goto(origin+"/article");
  await toggle("outline");
  await toggle("reader");
  await web.waitForSelector("[data-air-reader] dialog");
  await options.bringToFront();
  await options.goto("chrome://extensions/");
  const card=options.locator("extensions-item").filter({hasText:"Air"});
  assert.equal(await card.count(),1);
  await card.locator("#enableToggle").click();
  await web.bringToFront();
  await web.waitForSelector("[data-air-reader], [data-air-outline]",{state:"detached",timeout:4000});
  assert.deepEqual(errors,[]);
  console.log("通过 · 在隔离浏览器中停用整个扩展后撤回阅读与大纲");

}

try {
  await setup();
  await test();
} catch (error) {
  console.error(error,"弹窗现场",await targetWindow().catch(()=>null), "页面错误",errors);
  throw error;
} finally {
  await closePopup().catch(()=>{});
  await context?.close();
  fs.rmSync(temp,{recursive:true,force:true,maxRetries:3});
}
