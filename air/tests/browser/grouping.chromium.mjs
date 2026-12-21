// [INPUT] 构建好的 Air、测试浏览器和本机合成站点。
// [OUTPUT] 原生组、手动操作、跨窗与重启后的防重复检查。
// [POS] 使用同一临时配置启动两次，验证实际存储。
// [PROTOCOL] 只对临时实例内的合成网页进行建组、关窗和移动。
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";

const {chromium}=createRequire(import.meta.url)(process.env.AIR_VIDEO_PLAYWRIGHT || "playwright");
const dir=fs.mkdtempSync(path.join(os.tmpdir(),"air-groups-"));
const ext=path.join(dir,"air");
const delay=()=>new Promise(resolve=>setTimeout(resolve,1050));
const titles=["示例新闻","新电源 - 示例新闻","小米融资 - 示例新闻"];
const errors=[];
let context;

async function launch() {
  context=await chromium.launchPersistentContext(path.join(dir,"profile"),{
    executablePath:process.env.AIR_VIDEO_CHROMIUM,headless:true,ignoreDefaultArgs:["--disable-extensions"],
    args:["--no-first-run","--no-default-browser-check","--disable-component-update","--disable-background-networking",
      "--host-resolver-rules=MAP * ~NOTFOUND","--load-extension="+ext,"--disable-extensions-except="+ext],
  });
  context.setDefaultTimeout(6500);
  context.on("weberror",e=>errors.push(e.error().message));
  await context.route("https://*.test/**",route=>{
    const url=new URL(route.request().url());
    const title=url.hostname==="news.test" && titles[Number(url.pathname.slice(1))] || url.pathname;
    return route.fulfill({contentType:"text/html; charset=utf-8",body:"<title>"+title+"</title>阅读"});
  });
  const sw=context.serviceWorkers().find(w=>w.url().endsWith("background.js")) ??
    await context.waitForEvent("serviceworker",{predicate:w=>w.url().endsWith("background.js")});
  const page=context.pages()[0];
  await page.goto(sw.url().replace("background.js","options.html"));
  const toggle=k=>page.locator('[data-tabs="'+k+'"] input');
  const windowId=await page.evaluate(async()=>(await chrome.windows.getCurrent()).id);
  const create=async(host,count,start=0,win=windowId)=>{
    const ids=[];
    for (let i=0;i<count;i++) {
      const url="about:blank#"+win+"-"+i+"-"+start;
      const ready=context.waitForEvent("page",{predicate:async p=>{
        await p.waitForLoadState("domcontentloaded");
        return p.url()===url;
      }});
      const id=await page.evaluate(async({windowId,url})=>(await chrome.tabs.create({windowId,active:false,url})).id,{windowId:win,url});
      await (await ready).goto("https://"+host+"/"+(start+i));
      ids.push(id);
    }
    return ids;
  };
  const read=()=>page.evaluate(async()=>({
    groups:await chrome.tabGroups.query({}),tabs:await chrome.tabs.query({windowType:"normal"}),
  }));
  const wait=async(title,n)=>{
    for (let i=0;i<60;i++) {
      const {groups,tabs}=await read();
      const g=groups.find(t=>t.title===title);
      if (g && tabs.filter(t=>t.groupId===g.id).length===n) break;
      await new Promise(resolve=>setTimeout(resolve,100));
    }
    const {groups,tabs}=await read();
    const matching=groups.filter(g=>g.title===title);
    assert.equal(matching.length,1,JSON.stringify({title,groups,tabNames:tabs.map(x=>x.title)}));
    const group=matching[0];
    const ids=tabs.filter(t=>t.groupId===group.id).map(t=>t.id);
    assert.equal(ids.length,n);
    return {group,ids};
  };
  return {page,toggle,windowId,create,read,wait};
}

try {
  fs.cpSync(fileURLToPath(new URL("../../build/browser/",import.meta.url)),ext,{recursive:true});
  const manifest=JSON.parse(fs.readFileSync(path.join(ext,"manifest.json")));
  manifest.permissions.push(...manifest.optional_permissions);
  delete manifest.optional_permissions;
  fs.writeFileSync(path.join(ext,"manifest.json"),JSON.stringify(manifest));
  const {page,toggle,create,read,wait}=await launch();
  await toggle("enabled").click();
  await toggle("group").waitFor();
  assert.equal(await toggle("group").isChecked(),false);
  const news=await create("news.test",3);
  const media=await create("media.test",2);
  await delay();
  const before=await read();
  assert.equal(before.groups.length,0);
  await toggle("group").click();
  const {group,ids}=await wait("示例新闻",3);
  assert.deepEqual(ids,news);
  assert.equal(await toggle("idle").isChecked(),false);
  const now=await read();
  assert.deepEqual(now.tabs.map(t=>t.id),before.tabs.map(t=>t.id));
  assert.equal(now.tabs.find(t=>t.active).id,before.tabs.find(t=>t.active).id);
  assert.equal(now.groups.length,1);
  console.log("通过 · 按开关处理已有三页，两个视频保持原位，焦点不变");
  const more=await create("news.test",5,3);
  assert.deepEqual((await wait("示例新闻",8)).ids,[...news,...more]);
  const [external]=await create("external.test",1);
  await page.evaluate(({groupId,tabIds})=>chrome.tabs.group({groupId,tabIds}),{groupId:group.id,tabIds:[external]});
  const [extra]=await create("news.test",1,42);
  const mixed=await wait("示例新闻",10);
  assert.equal(mixed.group.id,group.id);
  assert(mixed.ids.includes(external) && mixed.ids.includes(extra));
  await page.evaluate(ids=>chrome.tabs.ungroup(ids),[external,extra]);
  console.log("通过 · 末尾混入外站页后原组继续接收本站，保留外站页");
  await page.evaluate(id=>chrome.tabs.ungroup(id),news[1]);
  await create("news.test",1,8);
  await delay();
  const appended=await wait("示例新闻",8);
  assert.equal(appended.group.id,group.id);
  assert(!appended.ids.includes(news[1]));
  await page.evaluate(id=>chrome.tabGroups.update(id,{title:"我的资料",color:"blue"}),group.id);
  await create("news.test",3,9);
  await delay();
  assert.equal((await read()).groups.length,1);
  assert.equal((await wait("我的资料",8)).group.color,"blue");
  console.log("通过 · 连开五页复用、手动移出、站名变化和手动改名保护");
  const other=await page.evaluate(async()=>(await chrome.windows.create({url:"about:blank",focused:false})).id);
  await Promise.all([create("same.test",3),create("same.test",3,3,other)]);
  const winner=await wait("same.test",3);
  await delay();
  assert.equal((await wait("same.test",3)).group.id,winner.group.id);
  assert.equal((await read()).tabs.filter(t=>t.url.includes("same.test") && t.groupId===-1).length,3);
  const saved=await create("archive.test",3,0,other);
  assert.deepEqual((await wait("archive.test",3)).ids,saved);
  const manual=await create("previous.test",1,0,other);
  await page.evaluate(async({tabIds,windowId})=>{
    const id=await chrome.tabs.group({tabIds,createProperties:{windowId}});
    await chrome.tabGroups.update(id,{title:"previous.test"});
  },{tabIds:manual,windowId:other});
  await page.evaluate(id=>chrome.windows.remove(id),other);
  await create("archive.test",3,3);
  await create("previous.test",3,3);
  await delay();
  assert(!(await read()).groups.some(g=>["archive.test","previous.test"].includes(g.title)));
  console.log("通过 · 双窗并发只建一次，整窗关闭后不重建手动组或自动组");
  await create("media.test",1,2);
  const mediaGroup=await wait("media.test",3);
  assert.deepEqual(mediaGroup.ids.slice(0,2),media);
  await toggle("group").click();
  await toggle("group").waitFor();
  await create("paused.test",3);
  await delay();
  assert(!(await read()).groups.some(g=>g.title==="paused.test"));
  const existing=await create("manual.test",1);
  const custom=await page.evaluate(async tabIds=>{
    const id=await chrome.tabs.group({tabIds});
    await chrome.tabGroups.update(id,{title:"manual.test",color:"yellow"});
    return id;
  },existing);
  await create("manual.test",2,1);
  await toggle("group").click();
  assert.equal((await wait("manual.test",3)).group.id,custom);
  assert.equal((await wait("manual.test",3)).group.color,"yellow");
  await wait("paused.test",3);
  const stored=await page.evaluate(()=>chrome.storage.local.get(null));
  assert(!/示例新闻|archive\.test|https:\/\/manual/.test(JSON.stringify(stored)));
  console.log("通过 · 停用、恢复、复用同站同名手动组且保留颜色，本机标记不存明文网址");
  await context.close();
  const next=await launch();
  assert(await next.toggle("group").isChecked());
  await next.create("archive.test",3,6);
  await next.create("fresh.test",3);
  await next.wait("fresh.test",3);
  await delay();
  assert(!(await next.read()).groups.some(g=>g.title==="archive.test"));
  assert.equal((await next.read()).tabs.filter(t=>t.url.includes("archive.test") && t.groupId===-1).length,3);
  const returned=await next.create("archive.test",1,12);
  const reopened=await next.page.evaluate(async tabIds=>{
    const id=await chrome.tabs.group({tabIds});
    await chrome.tabGroups.update(id,{title:"archive.test",color:"green"});
    return id;
  },returned);
  assert.equal((await next.wait("archive.test",4)).group.id,reopened);
  assert.deepEqual(errors,[]);
  console.log("通过 · 同一配置重启后保留防重记录，其他站点正常分组");
} finally {
  await context?.close();
  fs.rmSync(dir,{recursive:true,force:true,maxRetries:3});
}
