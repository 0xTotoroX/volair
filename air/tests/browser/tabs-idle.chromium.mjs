// [INPUT] 已构建的 Air、测试版 Chromium、临时配置和本机离线网页。
// [OUTPUT] 用真实的半小时检查休眠、跳过、标签位置和恢复。约需 30 至 36 分钟。
// [POS] 独立验收。测试配置中预授权，不附加会把后台页强制获焦的调试器。
// [PROTOCOL] 仅在临时副本添加测试入口，不修改运行代码、判断条件或系统时间。
import {spawn} from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import http from "node:http";
import {once} from "node:events";
import {fileURLToPath} from "node:url";

const executable=process.env.AIR_VIDEO_CHROMIUM;
if (!executable || !fs.existsSync(executable)) throw Error("请设置 AIR_VIDEO_CHROMIUM");
const dir=fs.mkdtempSync(path.join(os.tmpdir(),"air-idle-"));
const ext=path.join(dir,"air");
const pages={plain:"",draft:"<textarea>草稿</textarea>",video:"<video></video>",frames:"<iframe></iframe>",
  named:"",pinned:"",group:"",reading:""};
const server=http.createServer((req,res)=>{
  if (req.method==="POST" && req.url==="/report") {
    let message="";
    req.on("data",d=>{ message+=d; });
    req.on("end",()=>{
      res.end("ok");
      const item=JSON.parse(message);
      console.log(new Date().toISOString(),item);
      if ("passed" in item) stop(item.passed ? 0 : 1);
    });
    return;
  }
  const name=req.url.slice(1);
  if (!Object.hasOwn(pages,name)) { res.writeHead(404); res.end(); return; }
  res.writeHead(200,{"Content-Type":"text/html; charset=utf-8"});
  res.end("<title>"+name+"</title><main><article>海岸漫行</article>"+pages[name]+"</main>");
});

// 此函数只在临时扩展的设置页运行，所有依赖均由参数传入。
async function verify(origin,names,restoreOnly) {
  const tell=data=>fetch(origin+"/report",{method:"POST",body:JSON.stringify(data)}).then(r=>r.text());
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  try {
    const self=await chrome.tabs.getCurrent();
    if (self.incognito) return;
    const windowId=self.windowId;
    const tabs={};
    for (const name of names) {
      const t=await chrome.tabs.create({url:origin+"/"+name,windowId,active:false,pinned:name==="pinned"});
      tabs[name]=t.id;
    }
    const id=await chrome.tabs.group({tabIds:[tabs.group]});
    await chrome.tabGroups.update(id,{title:"资料"});
    await chrome.tabs.update(tabs.reading,{active:true});
    await chrome.storage.session.set({["air.task."+tabs.named]:"阅读"});
    const get=async()=>{
      const all=await chrome.tabs.query({windowId});
      const result={};
      for (const name of names) {
        const matches=all.filter(t=>t.url===origin+"/"+name);
        if (matches.length!==1) throw Error(name+" 的标签数发生了变化");
        result[name]=matches[0];
      }
      return result;
    };
    await pause(1500);
    const initial=await get();
    if (Object.values(initial).some(t=>t.status!=="complete" || t.discarded) || !initial.reading.active)
      throw Error("测试页面未就绪");
    const [view]=await chrome.scripting.executeScript({target:{tabId:tabs.plain},
      func:()=>[document.hidden,document.hasFocus(),performance.getEntriesByType("visibility-state").at(-1)?.name]});
    if (!view.result[0] || view.result[1] || view.result[2]!=="hidden") throw Error("无法确认后台可见状态");
    await chrome.storage.local.set({"air.tabs.v1":{enabled:true,idle:!restoreOnly}});
    if (!await chrome.runtime.sendMessage({type:"air.tabs.sync"})) throw Error("未启用检查");
    // 手动任务不会被 Air 休眠。另行模拟浏览器自己的内存节省，核对标签编号变化。
    if (restoreOnly) {
      const saved=await chrome.tabs.discard(tabs.named);
      if (!saved.discarded || saved.index!==initial.named.index || saved.url!==initial.named.url)
        throw Error("浏览器休眠结果不符");
      const key="air.task."+saved.id;
      for (let i=0;i<25;i++) {
        const tasks=await chrome.storage.session.get(null);
        if (tasks[key]==="阅读" && Object.keys(tasks).filter(k=>k.startsWith("air.task.")).length===1) break;
        await pause(100);
      }
      await chrome.tabs.update(saved.id,{active:true});
      for (let i=0;i<25;i++) {
        await pause(200);
        const {named}=await get();
        const tasks=await chrome.storage.session.get(null);
        if (named.active && !named.discarded && named.status==="complete" && named.index===saved.index &&
            tasks["air.task."+named.id]==="阅读" && Object.keys(tasks).filter(k=>k.startsWith("air.task.")).length===1) {
          await tell({passed:true,taskPreserved:true,idChanged:saved.id!==tabs.named});
          return;
        }
      }
      throw Error("未恢复原始任务");
    }
    const start=Date.now();
    await tell({ready:true,alarm:await chrome.alarms.get("air.tabs.idle")});
    let hiddenAt=0;
    setTimeout(async()=>{
      await chrome.tabs.update(self.id,{active:true});
      hiddenAt=Date.now();
      await tell({leftReadingAfter: hiddenAt-start});
    },28.5*60000);

    for (let i=1;i<=37;i++) {
      await pause(60000);
      // 部分浏览器会在释放页面后分配新的标签编号。按完整网址定位，再比对顺序。
      const now=await get();
      const elapsed=Date.now()-start;
      const asleep=names.filter(k=>now[k].discarded);
      if (i%5===0 || asleep.length) await tell({elapsed,asleep});
      if (names.some(k=>now[k].index!==initial[k].index)) throw Error("标签顺序发生了变化");
      if (!asleep.length) continue;
      if (asleep.length!==1 || asleep[0]!=="plain" || !hiddenAt || now.reading.active ||
          Date.now()-initial.plain.lastAccessed<1_800_000) throw Error("休眠对象或时间不符");
      const groups=await chrome.tabGroups.query({windowId});
      if (groups.length!==1 || groups[0].id!==id || now.group.groupId!==id) throw Error("原生分组变化");
      await chrome.tabs.update(now.plain.id,{active:true});
      for (let retry=0;retry<24;retry++) {
        await pause(250);
        const {plain}=await get();
        if (plain.active && plain.status==="complete" && !plain.discarded && plain.index===initial.plain.index) {
          await tell({passed:true,restored:true,idChanged:now.plain.id!==initial.plain.id});
          return;
        }
      }
      throw Error("切回未能恢复");
    }
    throw Error("未观察到休眠");
  } catch (error) { await tell({passed:false,error:String(error)}); }
}

let browser,timeout;
function stop(code) {
  if (process.exitCode!=null) return;
  process.exitCode=code;
  clearTimeout(timeout);
  browser?.kill("SIGTERM");
}
try {
  fs.cpSync(fileURLToPath(new URL("../../build/browser/",import.meta.url)),ext,{recursive:true});
  server.listen(0,"127.0.0.1");
  await once(server,"listening");
  const origin="http://127.0.0.1:"+server.address().port;
  const mf=JSON.parse(fs.readFileSync(path.join(ext,"manifest.json")));
  mf.permissions.push(...mf.optional_permissions);
  delete mf.optional_permissions;
  mf.host_permissions=["http://127.0.0.1/*"];
  fs.writeFileSync(path.join(ext,"manifest.json"),JSON.stringify(mf));
  fs.appendFileSync(path.join(ext,"background.js"),
    '\nchrome.runtime.onInstalled.addListener(()=>chrome.tabs.create({url:chrome.runtime.getURL("options.html?test")}));');
  fs.appendFileSync(path.join(ext,"options.html"),'<script src="verify.js"></script>');
  const args=[origin,Object.keys(pages),process.argv.includes("--restore-only")];
  fs.writeFileSync(path.join(ext,"verify.js"),"("+verify.toString()+")(..."+JSON.stringify(args)+");");
  browser=spawn(executable,["--headless=new","--no-first-run","--no-default-browser-check","--disable-sync",
    "--disable-default-apps","--disable-background-networking","--disable-component-update","--no-proxy-server",
    "--host-resolver-rules=MAP * ~NOTFOUND,EXCLUDE 127.0.0.1","--user-data-dir="+path.join(dir,"profile"),
    "--load-extension="+ext,"--disable-extensions-except="+ext,"about:blank"],{stdio:"ignore"});
  timeout=setTimeout(()=>stop(2),process.argv.includes("--restore-only") ? 30000 : 39*60000);
  for (const sig of ["SIGINT","SIGTERM"]) process.once(sig,()=>stop(2));
  await once(browser,"exit");
  process.exitCode ??= 3;
} finally {
  clearTimeout(timeout);
  server.close();
  fs.rmSync(dir,{recursive:true,force:true,maxRetries:3});
}
