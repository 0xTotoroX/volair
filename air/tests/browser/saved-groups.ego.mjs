// [INPUT] 本地 ego lite、已构建的 Air、Playwright、macOS 编译工具和 LevelDB。
// [OUTPUT] 使用独立配置和真实原生通信验证关闭、删除、重启及故障。
// [POS] 专用安装的端到端验收，通用包另见 grouping.chromium.mjs。
// [PROTOCOL] 测试只用临时 HOME、用户目录和合成网页。禁止写入日常配置或数据库。
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {setTimeout as delay} from "node:timers/promises";

const {chromium}=createRequire(import.meta.url)(process.env.AIR_VIDEO_PLAYWRIGHT||"playwright");
const root=path.resolve(import.meta.dirname,"../..");
const home=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),"air-ego-check-")));
const env={...process.env,HOME:home,CFFIXED_USER_HOME:home,TMPDIR:home};
const support=home+"/Library/Application Support";
const user=support+"/Citro Labs/ego lite", ext=home+"/air";
const host=support+"/Air/GroupCheck/air-check-groups";
const service="org.volair.air.saved_groups";
const registration=support+"/Google/Chrome/NativeMessagingHosts/"+service+".json";
const hash=s=>createHash("sha256").update(s.normalize("NFKC").toLowerCase()).digest("hex");
let ctx,page;
const errors=[];

function install(...args) {
  // 双重确认测试安装器只会写到临时用户目录。
  const isolated=execFileSync(process.execPath,["-p","require('node:os').homedir()"],{env,encoding:"utf8"}).trim();
  assert.equal(isolated,home);
  execFileSync(process.execPath,[root+"/install.mjs","browser",ext,...args],{env});
  const mf=ext+"/manifest.json";
  const manifest=JSON.parse(fs.readFileSync(mf));
  const native=manifest.permissions.includes("nativeMessaging");
  manifest.permissions.push(...manifest.optional_permissions);
  delete manifest.optional_permissions;
  fs.writeFileSync(mf,JSON.stringify(manifest));
  return native;
}

async function launch() {
  ctx=await chromium.launchPersistentContext(user,{
    env,executablePath:"/Applications/ego lite.app/Contents/MacOS/ego lite",headless:true,
    timeout:18000,ignoreDefaultArgs:["--disable-extensions"],args:["--no-first-run","--no-default-browser-check",
      "--disable-component-update","--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND",
      "--load-extension="+ext,"--disable-extensions-except="+ext],
  });
  ctx.setDefaultTimeout(8000);
  ctx.on("weberror",e=>errors.push(e.error().message));
  await ctx.route("https://*.test/**",route=>{
    const url=new URL(route.request().url());
    const name=url.hostname==="news.test" && !url.pathname.startsWith("/plain")?" - 试验日报":"";
    return route.fulfill({contentType:"text/html; charset=utf-8",body:"<title>合成网页 "+url.pathname+name+"</title>阅读"});
  });
  const sw=ctx.serviceWorkers().find(w=>w.url().endsWith("background.js"))??
    await ctx.waitForEvent("serviceworker",{predicate:w=>w.url().endsWith("background.js")});
  page=ctx.pages()[0];
  await page.goto(sw.url().replace("background.js","options.html"));
  return page.evaluate(async()=>(await chrome.windows.getCurrent()).id);
}
const read=()=>page.evaluate(async()=>({
  groups:(await chrome.tabGroups.query({})).map(g=>[g.id,g.title]),
  tabs:(await chrome.tabs.query({windowType:"normal"})).map(t=>[t.id,t.groupId,t.windowId,t.status]),
  health:(await chrome.storage.local.get("air.savedCheck.health"))["air.savedCheck.health"],
  waiting:!!(await chrome.alarms.get("air.savedCheck.retry")),
}));
async function until(test,reason,ms=10000) {
  const end=Date.now()+ms;
  do {const result=await test(); if (result) return result; await delay(120);} while (Date.now()<end);
  assert.fail(reason+" "+JSON.stringify(await read()));
}
let seq=0;
async function create(win,host,count,plain=false) {
  const ids=[];
  for(let i=0;i<count;i++){
    const url="about:blank#air-"+(++seq);
    const ready=ctx.waitForEvent("page",{predicate:async t=>{
      await t.waitForLoadState("domcontentloaded");
      return t.url()===url;
    }});
    const id=await page.evaluate(async({windowId,url})=>(await chrome.tabs.create({windowId,active:false,url})).id,
      {windowId:win,url});
    await (await ready).goto("https://"+host+"/"+(plain?"plain":"")+seq);
    ids.push(id);
  }
  return ids;
}
const windowId=()=>page.evaluate(async()=>(await chrome.windows.create({url:"about:blank",focused:false})).id);
const closeWindow=id=>page.evaluate(id=>chrome.windows.remove(id),id);
const closeTabs=ids=>page.evaluate(async ids=>{for(const id of ids)await chrome.tabs.remove(id)},ids);
async function group(title,count,ms) {
  return until(async()=>{
    const {groups,tabs}=await read();
    const same=groups.filter(g=>g[1]===title);
    assert(same.length<=1,"同名组重复");
    return same.length && tabs.filter(t=>t[1]===same[0][0]).length===count && same[0][0];
  },"未得到预期的组 "+title,ms);
}
async function saved(title,expected) {
  return until(async()=>{
    const value=await page.evaluate(async({service,digest})=>{
      const profile=(await chrome.storage.local.get("air.savedCheck.profile"))["air.savedCheck.profile"];
      return chrome.runtime.sendNativeMessage(service,{v:1,profile,checks:[[digest]]});
    },{service,digest:hash(title)});
    return value?.matches?.[0]===expected && value;
  },"保存状态不符 "+title);
}
async function loose(ids) {
  const {tabs}=await read();
  assert(ids.every(id=>tabs.some(t=>t[0]===id && t[1]===-1)));
}
async function retryNow(){
  await page.evaluate(()=>chrome.alarms.create("air.savedCheck.retry",{when:Date.now()+120}));
}

try {
  const prefix=process.arch==="arm64"?"/opt/homebrew":"/usr/local";
  execFileSync("/usr/bin/clang++",["-std=c++20","-Wall","-Wextra","-Werror","-I"+prefix+"/include",
    root+"/tests/browser/saved-records.cc",prefix+"/lib/libleveldb.a",prefix+"/lib/libsnappy.a",
    "-o",home+"/test-records"],{env});
  execFileSync(home+"/test-records",[],{env,stdio:"inherit"});
  assert(!install());
  await launch();
  await ctx.close();
  assert(install("--upgrade","--ego-profile","Default"));
  assert(fs.existsSync(host));
  assert.equal(fs.statSync(host).mode & 0o777,0o700);
  assert(install("--upgrade"),"原地升级丢失核对权限");
  const win=await launch();
  assert.deepEqual(JSON.parse(fs.readFileSync(registration)).allowed_origins,
    [await page.evaluate(()=>chrome.runtime.getURL(""))]);
  const toggle=k=>page.locator('[data-tabs="'+k+'"] input');
  await toggle("enabled").click();
  await toggle("group").click();
  const news=await create(win,"news.test",3);
  await group("试验日报",3);
  await saved("试验日报",true);
  assert.equal((await read()).health,"ready");
  const wrong=await page.evaluate(service=>chrome.runtime.sendNativeMessage(service,
    {v:1,profile:crypto.randomUUID(),checks:[["0".repeat(64)]]}),service);
  assert.deepEqual(wrong,{v:1,unavailable:true});
  console.log("通过 · 仅专用安装启用本机核对，错误配置不返回结果");

  await closeTabs(news);
  await saved("试验日报",false);
  const start=Date.now();
  const again=await create(win,"news.test",3);
  const recreated=await group("试验日报",3);
  await saved("试验日报",true);
  assert(Date.now()-start>1450,"未经二次核对就重建");
  const more=await create(win,"news.test",1);
  assert.equal(await group("试验日报",4),recreated);
  console.log("通过 · 逐页关完已无保存组，重开三页自动恢复，第四页沿用同一组");
  await closeTabs([...again,...more]);
  await saved("试验日报",false);
  await create(win,"news.test",3,true);
  await group("news.test",3);
  await saved("news.test",true);
  console.log("通过 · 同站重新建组时兼容标题变化");

  if (process.argv.includes("--full-recheck")) {
    // 无头模式没有 macOS 的保存菜单。先对真实组取一次“存在”的回执，
    // 在临时 HOME 中短暂重放该回执。撤掉回执时不给扩展发送任何事件。
    const first=await create(win,"pending.test",3);
    await group("pending.test",3);
    const positive=await saved("pending.test",true);
    await closeTabs(first);
    await saved("pending.test",false);
    fs.renameSync(host,host+".real");
    fs.writeFileSync(host,`#!/usr/bin/python3
import json,sys,struct
size,=struct.unpack("=I",sys.stdin.buffer.read(4))
assert json.loads(sys.stdin.buffer.read(size))["checks"]==[["${hash("pending.test")}"]]
reply=b'${JSON.stringify(positive)}'
sys.stdout.buffer.write(struct.pack("=I",len(reply))+reply)
`,{mode:0o700});
    const pending=await create(win,"pending.test",3);
    await until(async()=>(await read()).waiting,"保存列表命中后没有启动复查");
    await loose(pending);
    assert.equal((await read()).health,"ready");
    const timer=Date.now();
    fs.renameSync(host+".real",host);
    await group("pending.test",3,85000);
    const elapsed=Date.now()-timer;
    assert(elapsed>=55000,"有其他事件提前触发，未覆盖真实定时器");
    await until(async()=>!(await read()).waiting,"无待建组时复查未停止");
    console.log("通过 · 模拟保存菜单静默删除，原有三页自动归组，实际复查耗时",elapsed,"ms");
  }

  const other=await windowId();
  await create(other,"archive.test",3);
  await group("archive.test",3);
  await saved("archive.test",true);
  await closeWindow(other);
  const extra=await create(win,"archive.test",3);
  await until(async()=>(await read()).waiting,"未登记待核对组");
  await saved("archive.test",true);
  await loose(extra);
  await ctx.close();
  const restarted=await launch();
  await saved("archive.test",true);
  const blocked=await create(restarted,"archive.test",3);
  await until(async()=>(await read()).waiting,"重启后未登记待核对组");
  await delay(2100);
  await loose(blocked);
  console.log("通过 · 整窗关闭仍保留旧组，重启后保持防重");

  fs.renameSync(host,host+".offline");
  const safe=await create(restarted,"offline.test",3);
  await until(async()=>(await read()).health==="unavailable","未发现工具不可用");
  await loose(safe);
  const status=page.locator('[data-tabs="group"] [role="status"]');
  await status.waitFor();
  assert.equal(await status.textContent(),"暂停新建");
  await page.setViewportSize({width:360,height:780});
  await page.emulateMedia({colorScheme:"dark"});
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  assert(await toggle("group").isChecked());
  fs.renameSync(host+".offline",host);
  await retryNow();
  await group("offline.test",3);
  await status.waitFor({state:"detached"});
  await loose(blocked);
  console.log("通过 · 核对工具离线时禁止盲建，恢复后重新核对，仍保留其他站点的防重");

  const concurrent=await windowId();
  await Promise.all([create(concurrent,"race.test",3),create(restarted,"race.test",3)]);
  await group("race.test",3);
  await delay(2000);
  await group("race.test",3);
  await toggle("group").click();
  await until(async()=>!(await read()).waiting,"关闭分组后仍在复查");
  await loose(blocked);
  await group("race.test",3);
  assert.deepEqual(errors,[]);
  console.log("通过 · 双窗同时请求只建一个组");
  await ctx.close();
  assert(!install("--upgrade","--ego-profile","Default","--remove-group-check"));
  assert(!fs.existsSync(host) && !fs.existsSync(registration));
  console.log("通过 · 回退移除工具和专用权限");
} finally {
  await ctx?.close();
  fs.rmSync(home,{recursive:true,force:true});
}
