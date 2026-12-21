// [INPUT] 浏览器 Air 构建产物、测试 Chromium 与离线网页。
// [OUTPUT] 检查搜索、任务、重复项、激活、休眠开关和停用回退。
// [POS] 使用临时副本预授标签读取和测试域名，定时器仍由真实开关申请。
// [PROTOCOL] 仅测试夹具可建组、移动或删除合成标签。
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {createRequire} from "node:module";
import {fileURLToPath} from "node:url";
import {execFileSync} from "node:child_process";

const {chromium} = createRequire(import.meta.url)(process.env.AIR_VIDEO_PLAYWRIGHT || "playwright");
const temp = fs.mkdtempSync(path.join(os.tmpdir(),"air-tabs-"));
const ext = path.join(temp,"air");
const fixture = "https://guide.test";
const errors = [];
let context;
async function shot(page,name) {
  const dir = process.env.AIR_TEST_SHOTS;
  if (!dir) return;
  fs.mkdirSync(dir,{recursive:true});
  await page.screenshot({path:path.join(dir,"tabs-"+name+".png")});
}

try {
  fs.cpSync(fileURLToPath(new URL("../../build/browser/",import.meta.url)),ext,{recursive:true});
  const manifest = JSON.parse(fs.readFileSync(path.join(ext,"manifest.json")));
  manifest.permissions.push("tabs","tabGroups");
  manifest.optional_permissions=["alarms"];
  manifest.host_permissions = [fixture+"/*"];
  fs.writeFileSync(path.join(ext,"manifest.json"),JSON.stringify(manifest));
  // 只在临时目录导出实际的休眠检查函数，验证静态页与有交互状态的页面。
  execFileSync(process.env.AIR_BUN || "bun",["build",fileURLToPath(new URL("../../src/browser/tabs/idle.ts",import.meta.url)),
    "--outfile",path.join(ext,"checks.js"),"--target=browser","--minify"],{stdio:"pipe"});
  const seed = {lists:[{title:"常用",items:[
    {name:"海岸",url:fixture+"/coast"},{name:"从头阅读",url:fixture+"/coast#start"},
  ]}]};
  fs.writeFileSync(path.join(ext,"bookmarks.json"),JSON.stringify(seed));
  context = await chromium.launchPersistentContext(path.join(temp,"profile"),{
    headless:true,executablePath:process.env.AIR_VIDEO_CHROMIUM,
    ignoreDefaultArgs:["--disable-extensions"],viewport:{width:1200,height:840},
    args:["--no-first-run","--no-default-browser-check","--disable-sync","--disable-background-networking",
      "--disable-component-update","--host-resolver-rules=MAP * ~NOTFOUND",
      "--load-extension="+ext,"--disable-extensions-except="+ext],
  });
  context.setDefaultTimeout(6000);
  context.on("weberror",event=>errors.push(event.error().message));
  const isWorker=w=>w.url().endsWith("/background.js");
  const sw=context.serviceWorkers().find(isWorker) ?? await context.waitForEvent("serviceworker",{predicate:isWorker});
  const base=sw.url().replace("background.js","");
  const options=context.pages()[0];
  await options.goto(base+"options.html");
  const toggle=key=>options.locator('[data-tabs="'+key+'"] input');
  assert.equal(await toggle("enabled").isChecked(),false);
  assert.equal(await toggle("idle").count(),0);
  const names={"/plan":"Air 阅读 计划","/notes":"Air 阅读 笔记","/coast":"海岸漫行",
    "/native":"原有分组内的网页",
    "/browsing":"新的网页","/long":"超长标题 ".repeat(40)};
  await context.route("https://*.test/**",route=>{
    const url=new URL(route.request().url());
    return route.fulfill({contentType:"text/html; charset=utf-8",body:
      "<!doctype html><title>"+(names[url.pathname]??url.pathname)+"</title><main><article>阅读</article></main>"});
  });
  const create=async url=>{
    const page=await context.newPage();
    await page.goto(url);
    return options.evaluate(async()=>(await chrome.tabs.query({currentWindow:true,active:true}))[0].id);
  };
  const first=await create(fixture+"/coast");
  const second=await create(fixture+"/coast");
  const plan=await create(fixture+"/plan");
  const notes=await create("https://notebook.test/notes");
  const original=await create(fixture+"/native");
  const long=await create(fixture+"/long");
  const group=await options.evaluate(async id=>{
    const groupId=await chrome.tabs.group({tabIds:[id]});
    await chrome.tabGroups.update(groupId,{title:"参考资料"});
    return groupId;
  },original);
  const home=await context.newPage();
  await home.goto(base+"newtab.html?test");
  const search=home.locator(".search-toggle:not(.edit-toggle)");
  const field=home.locator(".query-line input");
  const result=id=>home.locator('[data-tab="'+id+'"]');
  const open=home.locator(".tab-results");
  const count=async n=>home.waitForFunction(n=>document.querySelectorAll(".tab-link").length===n,n);
  const active=async id=>options.waitForFunction(async id=>(await chrome.tabs.get(id)).active,id);
  const manage=home.getByRole("button",{name:"整理",exact:true});
  const title=home.getByPlaceholder("任务名称");
  const save=home.getByRole("button",{name:"归入任务"});
  const clear=home.getByRole("button",{name:"移出任务"});
  const groups=()=>options.evaluate(async()=>(await chrome.tabGroups.query({})).map(g=>[g.id,g.title]));
  const tabs=()=>options.evaluate(async()=>(await chrome.tabs.query({currentWindow:true})).map(t=>t.id));
  const ids=await tabs();
  await search.click();
  assert.equal(await open.isVisible(),false);
  await options.bringToFront();
  await toggle("enabled").click();
  await toggle("idle").waitFor();
  await toggle("idle").click();
  await options.locator(".line.pending").waitFor({state:"detached"});
  await options.waitForFunction(async()=>(await chrome.alarms.get("air.tabs.idle"))?.periodInMinutes===5);
  assert.equal((await options.evaluate(()=>chrome.alarms.get("air.tabs.idle"))).periodInMinutes,5);
  await shot(options,"options");
  await options.setViewportSize({width:320,height:720});
  assert.equal(await options.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  await shot(options,"options-narrow");
  await options.setViewportSize({width:1200,height:840});
  await options.goto(base+"options.html?site="+encodeURIComponent("https://extra.test/*")+"#modules");
  await options.locator('[data-tabs="idle"] a').click();
  await options.getByRole("button",{name:"授权本站"}).waitFor();
  assert.deepEqual((await options.evaluate(()=>chrome.permissions.getAll())).origins,[fixture+"/*"]);
  await options.goto(base+"options.html");
  await home.bringToFront();
  await count(6);
  await home.getByRole("heading",{name:"参考资料"}).waitFor();
  await home.getByRole("heading",{name:"Air",exact:true,level:2}).waitFor();
  assert.deepEqual(await groups(),[[group,"参考资料"]]);
  const duplicates=home.getByRole("button",{name:"重复项 2"});
  await duplicates.click();
  await count(2);
  assert.deepEqual((await home.locator(".tab-link").evaluateAll(rows=>rows.map(r=>Number(r.dataset.tab)))).sort(),[first,second].sort());
  assert.equal(await home.locator("#search-results a").count(),0);
  await duplicates.click();
  await count(6);
  await shot(home,"open");
  await field.fill("阅读 笔记");
  await count(1);
  await field.press("ArrowDown");
  assert.equal(await result(notes).evaluate(el=>document.activeElement===el),true);
  await home.keyboard.press("ArrowUp");
  await field.press("Enter");
  await active(notes);
  await home.bringToFront();
  await field.fill("");
  await count(6);
  assert.deepEqual(await tabs(),ids);
  console.log("通过 · 默认关闭、开关同步、跨站临时归类、重复项、搜索与键盘切回");

  await manage.click();
  assert.equal(await result(original).isDisabled(),true);
  await result(first).click();
  await result(plan).click();
  await title.fill("海岸项目");
  assert.equal(await save.isEnabled(),true);
  await home.setViewportSize({width:320,height:720});
  await home.emulateMedia({colorScheme:"dark"});
  await shot(home,"narrow");
  assert.equal(await home.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  await home.setViewportSize({width:1200,height:840});
  await shot(home,"edit");
  await save.click();
  await home.getByRole("heading",{name:"海岸项目"}).waitFor();
  await field.fill("海岸项目");
  await count(2);
  assert.equal(await duplicates.count(),0);
  assert.deepEqual(await tabs(),ids);
  assert.deepEqual(await groups(),[[group,"参考资料"]]);
  assert.deepEqual(await options.evaluate(()=>chrome.storage.local.get("air.tabs.v1")),{"air.tabs.v1":{enabled:true,group:false,idle:true}});
  const tasks=()=>options.evaluate(async()=>Object.entries(await chrome.storage.session.get(null)).filter(([k])=>k.startsWith("air.task.")));
  assert.deepEqual((await tasks()).map(([,v])=>v),["海岸项目","海岸项目"]);
  assert.equal(await home.evaluate(()=>localStorage.getItem("air.bookmarks.v1")),null);
  await manage.click();
  await result(plan).click();
  await clear.click();
  await count(1);
  await manage.click();
  await result(first).click();
  await title.fill("修改途中");
  await title.press("Escape");
  assert.equal(await title.isVisible(),false);
  assert.deepEqual(await tasks(),[["air.task."+first,"海岸项目"]]);
  await field.fill("");
  await count(6);
  await manage.click();
  await result(long).click();
  await title.fill("过时操作");
  await options.evaluate(id=>chrome.tabs.update(id,{url:"https://guide.test/browsing"}),long);
  await home.getByText("已取消选择发生变化的标签页").waitFor();
  assert.equal(await save.isEnabled(),false);
  await home.keyboard.press("Escape");
  await field.press("Escape");
  await home.locator('#sites a[href="https://guide.test/coast"]').click();
  await active(second);
  await home.bringToFront();
  assert.equal(home.url(),base+"newtab.html?test");
  assert.deepEqual(await tabs(),ids);
  console.log("通过 · 手动归类、退出、窄屏深色、导航竞态和同窗复用，保留已打开的页面及原生组");

  await home.keyboard.press("/");
  await count(6);
  // 实际休眠和恢复另用无调试器的 tabs-idle.chromium.mjs 验收。
  await options.evaluate(id=>chrome.tabs.remove(id),first);
  await options.waitForFunction(async()=>!(await chrome.storage.session.getKeys()).some(k=>k.startsWith("air.task.")));
  await count(5);
  const newWin=await options.evaluate(async url=>chrome.windows.create({url,focused:false}),fixture+"/coast");
  const other=newWin.tabs[0].id;
  await home.bringToFront();
  await result(other).waitFor();
  assert.equal(await duplicates.count(),0);
  await manage.click();
  assert.equal(await result(other).isDisabled(),true);
  await home.keyboard.press("Escape");
  await result(other).click();
  await active(other);
  await options.waitForFunction(async id=>(await chrome.windows.get(id)).focused,newWin.id);
  await options.evaluate(id=>chrome.windows.remove(id),newWin.id);
  await home.bringToFront();
  await count(5);
  console.log("通过 · 关闭标签释放任务、跨窗口重复保留、显式切换窗口");

  // 大列表只合成元数据，不建立大量渲染进程。
  await search.click();
  const restore=await home.evaluateHandle(async()=>{
    const query=chrome.tabs.query;
    const {windowId}=await chrome.tabs.getCurrent();
    chrome.tabs.query=async()=>Array.from({length:180},(_,i)=>({
      id:1000+i,index:i,windowId,groupId:-1,title:"批量 "+(i===179?"末项":i),
      url:"https://offline.test/"+i,lastAccessed:10000-i,
    }));
    return ()=>{ chrome.tabs.query=query; };
  });
  try {
    await search.click();
    await field.fill("批量");
    await count(64);
    assert.equal(await home.locator(".search-count").innerText(),"180 项");
    await field.fill("末项");
    await count(1);
    assert.equal(await result(1179).isVisible(),true);
    await field.fill("批量");
    await field.press("ArrowUp");
    assert.equal(await result(1179).evaluate(el=>el===document.activeElement),true);
    await home.keyboard.press("Escape");
  } finally {
    await restore.evaluate(fn=>fn());
    await restore.dispose();
  }
  await search.click();
  await count(5);
  console.log("通过 · 180 个模拟标题分批渲染，可直接搜到末项并用键盘到达");

  const checks=await options.evaluate(async()=>{
    const {safeToSleep}=await import("./checks.js");
    // 自动化会强制标签获焦。用离线 DOM 分别给检查函数提供可见和隐藏状态，不改产品代码。
    const id=(await chrome.tabs.query({url:"https://guide.test/plan"}))[0].id;
    async function fixture(html,hidden=true,state="hidden",age=0,lastActive=0) {
      await chrome.scripting.executeScript({target:{tabId:id},func:(html,hidden,state)=>{
        Object.defineProperty(document,"visibilityState",{configurable:true,value:hidden?"hidden":"visible"});
        Object.defineProperty(document,"hasFocus",{configurable:true,value:()=>!hidden});
        Object.defineProperty(performance,"getEntriesByType",{configurable:true,
          value:()=>state?[{name:state,startTime:performance.now()}]:[]});
        document.body.innerHTML=html;
      },args:[html,hidden,state]});
      const results=await chrome.scripting.executeScript({target:{tabId:id},func:safeToSleep,
        args:["https://guide.test/plan",age,lastActive]});
      return results[0].result;
    }
    const article="<main>文章</main>";
    const results=[await fixture(article),await fixture(article,false),await fixture(article,true,""),
      await fixture(article,true,"visible"),await fixture(article,true,"hidden",1_800_000),
      await fixture(article,true,"hidden",0,Date.now()+60000)];
    for(const tag of ["<textarea>草稿</textarea>","<input>","<div contenteditable></div>","<audio></audio>",
      "<video></video>","<iframe></iframe>","<canvas></canvas>","<div data-air-reader></div>","<custom-editor></custom-editor>"])
      results.push(await fixture("<main>"+tag+"</main>"));
    return results;
  });
  assert.deepEqual(checks,[true,...Array(14).fill(false)]);
  // 已有历史或固定的 Air 页必须保留。只有新建的空白重复页可以归并。
  const blank = base+"newtab.html";
  const keep = await create(blank);
  const pinned = await options.evaluate(async url=>(await chrome.tabs.create({url,active:false,pinned:true})).id,blank);
  await options.waitForFunction(async id=>(await chrome.tabs.get(id)).status==="complete",pinned);
  await options.evaluate(async id=>{
    await chrome.tabs.update(id,{pinned:false});
    await chrome.tabs.reload(id);
  },pinned);
  await options.waitForFunction(async id=>(await chrome.tabs.get(id)).status==="complete",pinned);
  const duplicate = await createBlankInBackground(options,blank);
  await options.waitForFunction(async id=>!(await chrome.tabs.query({})).some(t=>t.id===id),duplicate);
  await active(keep);
  assert((await tabs()).includes(pinned));
  const historyPage=await context.newPage();
  await historyPage.goto(fixture+"/previous");
  await historyPage.goto(blank);
  await historyPage.waitForSelector(".launcher");
  assert(await historyPage.evaluate(()=>history.length>1));
  console.log("通过 · 新空白页复用不抢焦点，固定、重载和有导航历史的首页保留");

  await options.bringToFront();
  await toggle("enabled").click();
  await options.locator(".line.pending").waitFor({state:"detached"});
  await options.waitForFunction(async()=>!(await chrome.alarms.get("air.tabs.idle")));
  await home.bringToFront();
  await open.waitFor({state:"hidden"});
  assert.equal(await home.locator("#search-results a").count(),2);
  assert.equal(await home.evaluate(()=>localStorage.getItem("air.bookmarks.v1")),null);
  assert.equal((await tasks()).length,0);
  assert.deepEqual(await groups(),[[group,"参考资料"]]);
  await options.bringToFront();
  await toggle("enabled").click();
  await toggle("idle").waitFor();
  assert.equal(await toggle("idle").isChecked(),false);
  await options.evaluate(()=>chrome.permissions.remove({permissions:["alarms"]}));
  await toggle("idle").waitFor({state:"detached"});
  assert.equal(await toggle("enabled").isChecked(),false);
  assert.deepEqual(errors,[]);
  console.log("通过 · 休眠风险页、停用撤销定时检查、回到原收藏、浏览器组未改动");
} finally {
  await context?.close();
  fs.rmSync(temp,{recursive:true,force:true,maxRetries:3});
}

async function createBlankInBackground(options,url) {
  return options.evaluate(async url=>(await chrome.tabs.create({url,active:false})).id,url);
}
