// [INPUT] 合成图片、临时笔记与共享 VaultGuard。
// [OUTPUT] 无外网的授权、并发、复用、保护和保真回归。
// [POS] 通过与真实命令相同的预览和执行入口。
// [PROTOCOL] 不运行安装的应用或读取真实配置。
import { createHash } from "node:crypto";
import { afterEach, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { VaultGuard } from "./src/obsidian/vault-guard";
import { digest, verify, type Client } from "./src/obsidian/images/client";
import { scan, rewrite } from "./src/obsidian/images/markdown";
import { openSVG, preview, execute, interruptionMessage } from "./src/obsidian/images/workflow";
import { applyEdits } from "./src/obsidian/image-size";

const scratch:string[] = [];
afterEach(()=>{ for (const dir of scratch.splice(0)) rmSync(dir,{recursive:true,force:true}); });
const picture = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=","base64");
const url = "https://img.example.com/PicGo/2026/abc.png";
const remote = "![说明|450](https://site.example.com/a.png?private=123 \"标题\")";
const hash = digest(picture);
function fixture(body:string) {
  const parent = join(import.meta.dir,"..","artifacts");
  mkdirSync(parent,{recursive:true});
  const dir = mkdtempSync(join(parent,"images-"));
  scratch.push(dir);
  const base = join(dir,"vault");
  mkdirSync(base);
  const entries = new Map<string,any>();
  function add(path:string,value:string|Buffer) {
    mkdirSync(join(base,path,".."),{recursive:true});
    writeFileSync(join(base,path),value,{flag:"wx"});
    const file = {path,extension:path.split(".").pop()};
    entries.set(path,file);
    return file;
  }
  const file = add("notes/a.md",body);
  const read = () => readFileSync(join(base,file.path),"utf8");
  const guard = new VaultGuard(()=>base,join(dir,"locks"));
  const live = {active:true};
  const vault = {
    adapter:{getBasePath:()=>base,exists:async(path:string)=>existsSync(join(base,path))},
    getAbstractFileByPath:(p:string)=>entries.get(p),
    getFiles:()=>[...entries.values()],
    read:async()=>read(),
    createBinary:async(path:string,data:ArrayBuffer)=>add(path,Buffer.from(data)),
    process:async(_:any,fn:(s:string)=>string)=>writeFileSync(join(base,file.path),fn(read())),
  };
  const ctx:any = {guard,privacy:(p:string)=>p.includes("hidden")?"ignored":p.includes("private")?"private":"normal",
    app:{vault,workspace:{getActiveFile:()=>file,getLeavesOfType:()=>[]},
      metadataCache:{getFirstLinkpathDest:(src:string)=>vault.getFiles().find(f=>f.path.endsWith(src))}}};
  const calls:string[] = [];
  const host:Client = {
    validateSVG:async()=>{},
    status:async()=>({domain:"img.example.com",target:"test"}),
    fetch:async()=>{calls.push("fetch");return {bytes:picture,ext:"png"};},
    upload:async bytes=>{expect(bytes.equals(picture)).toBe(true);calls.push("upload");return url;},
  };
  const plan = (mode:"upload"|"download"|"svg"="upload")=>preview(ctx,live,file,mode,host);
  const run = (p:any,items=p.items)=>execute(ctx,live,p,items,host);
  return {dir,base,file,ctx,vault,read,add,host,guard,live,calls,plan,run};
}

test("表格、图注、宽高和 CRLF 保真，不碰块、元数据、代码和含糊语法",()=>{
  const raw = [
    "---","banner: ![[a.png]]","---","~~~","![[a.png]]","~~~","    ![[a.png]]",
    "前文 \x60![[不动.png]]\x60 %% ![[不动.png]] %%","<!-- ![[不动.png]] -->",
    "|图|说明|","|---|---|","|![[图.png\\|120x70]]|![图\\|88](<a b.png> '标题')|",
    "![[图.png|文字|90]] ![示例](a(2).png \"原文\")","![引用][id] ![[a.png#锚]] \\![[a.png]]",
    "![](http://unsafe.com/a) ![](https://127.0.0.1/a) ![](https://u:p@site.com/a) ![](file:///x.png)",
  ].join("\n");
  const refs = scan(raw);
  expect(refs.map(i=>i.source)).toEqual(["图.png","a b.png","图.png","a(2).png"]);
  const after = applyEdits(raw.replaceAll("\n","\r\n"),raw,refs.map(i=>rewrite(i,"x")));
  expect(after).toContain("|![\\|120x70](x)|![图\\|88](<x> '标题')|\r\n![文字|90](x) ![示例](x \"原文\")");
  expect(after).toContain("banner: ![[a.png]]");
});

test("私密、隐藏、同名、越库软链与已经公开的目标不进入候选",async()=>{
  const f = fixture("![[hidden/a.png]] ![[private/b.png]] ![[c.png]] ![[bad.png]] ![]("+url+")");
  for (const p of ["hidden/a.png","private/b.png","one/c.png","two/c.png","bad.png"]) f.add(p,picture);
  rmSync(join(f.base,"bad.png"));
  symlinkSync(join(f.base,"private/b.png"),join(f.base,"bad.png"));
  expect((await f.plan()).items).toHaveLength(0);
  f.file.path = "private/a.md";
  await expect(f.plan()).rejects.toThrow("不允许");
  expect(f.calls).toEqual([]);
  await expect(verify(f.base+"/Volair.app",f.base,new AbortController().signal)).rejects.toThrow("重新确认");
});

test("无预选、相同引用只传一次，未选项和原图保持原样",async()=>{
  const f = fixture("![[a.png|240]] ![[a.png]] "+remote);
  f.add("a.png",picture);
  const p = await f.plan();
  expect(p.items.length).toBe(3);
  await f.run(p,[]);
  expect(f.calls).toEqual([]);
  const result = await f.run(p,p.items.slice(0,2));
  expect(result.written).toBe(2);
  expect(f.calls).toEqual(["upload"]);
  expect(f.read()).toBe("![|240]("+url+") ![]("+url+") "+remote);
  expect(readFileSync(join(f.base,"a.png"))).toEqual(picture);
});

test("网络图片由原生端读取，单项失败不泄露 URL，不回写失败项",async()=>{
  const f = fixture(remote+" ![](https://fail.example.com/a.png)");
  const fetch = f.host.fetch;
  f.host.fetch = async src=>{ if (src.includes("fail.")) throw Error(src); return fetch(src); };
  const p = await f.plan();
  expect(f.calls).toEqual([]);
  const result = await f.run(p);
  expect(f.calls).toEqual(["fetch","upload"]);
  expect(result.written).toBe(1);
  expect(result.failures).toEqual(["第 1 行 · 处理失败。"]);
  expect(f.read()).toBe('![说明|450]('+url+' "标题") ![](https://fail.example.com/a.png)');
  expect(f.guard.state()).toBe("idle");
});

test("附件冲突换名，同内容复用，完整写入前 Git 不得运行",async()=>{
  const f = fixture(remote+" "+remote);
  const name = "air-"+hash;
  f.add("notes/"+name+".png","old");
  const create = f.vault.createBinary;
  let git:Promise<unknown>|undefined;
  f.vault.createBinary = async(path,data)=>{
    const out = await create(path,data);
    expect(f.guard.state()).toBe("busy");
    git = f.guard.run("git",f.live,async()=>f.read());
    return out;
  };
  const result = await f.run(await f.plan("download"));
  expect(result.written).toBe(2);
  expect(await git).toBe(f.read());
  expect(f.calls).toEqual(["fetch"]);
  expect(f.read()).toContain('./'+name+'-1.png "标题"');
  expect(readFileSync(join(f.base,"notes",name+".png"),"utf8")).toBe("old");
  writeFileSync(join(f.base,f.file.path),remote);
  f.vault.createBinary = async()=>{throw Error("不应新建");};
  expect((await f.run(await f.plan("download"))).written).toBe(1);
});

test("部分落盘后停用或修改笔记保留附件，跨实例阻断 Git，核对后可复用",async()=>{
  const f = fixture(remote);
  const create = f.vault.createBinary;
  f.vault.createBinary = async(path,data)=>{
    const file = await create(path,data);
    writeFileSync(join(f.base,f.file.path),"user");
    f.live.active = false;
    return file;
  };
  await expect(f.run(await f.plan("download"))).rejects.toThrow("中断");
  expect(f.read()).toBe("user");
  expect(readFileSync(join(f.base,"notes/air-"+hash+".png"))).toEqual(picture);
  const other = new VaultGuard(()=>f.base,join(f.dir,"locks"));
  await expect(other.run("git",{active:true},async()=>1)).rejects.toThrow("核对");
  other.acknowledge();
  f.live.active = true;
  writeFileSync(join(f.base,f.file.path),remote);
  expect((await f.run(await f.plan("download"))).written).toBe(1);
});

test("原图更换、审批后改选区、迟到上传和正文保存竞争均不覆盖",async()=>{
  const f = fixture("![[a.png]]");
  f.add("a.png",picture);
  const p = await f.plan();
  writeFileSync(join(f.base,"a.png"),"different");
  expect((await f.run(p)).written).toBe(0);
  expect(f.calls).toEqual([]);
  writeFileSync(join(f.base,"a.png"),picture);
  let selected = 1;
  const view = {file:f.file,getMode:()=>"source",editor:{getValue:f.read,listSelections:()=>[selected]}};
  f.ctx.app.workspace.getLeavesOfType = ()=>[{view}];
  const q = await f.plan();
  selected++;
  expect((await f.run(q)).written).toBe(0);
  expect(f.calls).toEqual([]);
  const upload = f.host.upload;
  f.host.upload = async()=>{ f.live.active = false; return url; };
  expect((await f.run(await f.plan())).written).toBe(0);
  expect(f.read()).toBe("![[a.png]]");
  f.live.active = true;
  f.host.upload = upload;
  f.vault.process = async(_,fn)=>{writeFileSync(join(f.base,f.file.path),"user");fn(f.read());};
  expect((await f.run(await f.plan())).written).toBe(0);
  expect(f.read()).toBe("user");
  expect(f.guard.state()).toBe("idle");
});

test("链接标题、属性及公式示例跳过，逐项授权仍需复核私密变化",async()=>{
  expect(scan('[文字](a "![例](a.png)") <b title="![[a.png]]"> $![[a.png]]$')).toHaveLength(0);
  const f = fixture("![[a.png]]");
  f.add("a.png",picture);
  const p = await f.plan();
  f.host.upload = async(_,__,permitted)=>{
    f.ctx.privacy = (path:string)=>path === "a.png"?"private":"normal";
    if (!permitted()) throw Error("拒绝");
    f.calls.push("upload");
    return url;
  };
  expect((await f.run(p)).written).toBe(0);
  expect(f.read()).toBe("![[a.png]]");
  expect(f.calls).toEqual([]);
});

test("排队时移动笔记不触发下载，上传中编辑保留成果和正文，写后回读失败保留保护",async()=>{
  const f = fixture(remote);
  const p = await f.plan("download");
  const first = f.guard.run("navigation",f.live,async()=>{f.file.path="notes/moved.md";});
  const pending = f.run(p);
  await first;
  expect((await pending).written).toBe(0);
  expect(f.calls).toEqual([]);
  f.file.path="notes/a.md";
  const upload = f.host.upload;
  f.host.upload = async()=>{
    writeFileSync(join(f.base,f.file.path),"edit");
    return url;
  };
  expect((await f.run(await f.plan())).written).toBe(0);
  expect(f.read()).toBe("edit");
  expect(f.guard.state()).toBe("idle");
  f.host.upload = upload;
  writeFileSync(join(f.base,f.file.path),remote);
  const process = f.vault.process;
  f.vault.process = async(file,fn)=>{await process(file,fn);writeFileSync(join(f.base,file.path),"edit2");};
  await expect(f.run(await f.plan())).rejects.toThrow("中断");
  expect(f.guard.state()).toBe("interrupted");
  expect(f.read()).toBe("edit2");
});

test("第二张下载时停止，弹窗失效后仍向启用中的模块提示核对已落盘附件",async()=>{
  const f = fixture(remote + "\n![](https://site.example.com/b.png)");
  const before = f.read();
  const control = new AbortController();
  const lifetime = {get active(){return f.live.active && !control.signal.aborted;}};
  const plan = await preview(f.ctx,lifetime,f.file,"download",f.host);
  expect(interruptionMessage(f.ctx,f.live)).toBeUndefined();
  const fetch = f.host.fetch;
  f.host.fetch = async source=>{
    if (!source.endsWith("b.png")) return fetch(source);
    expect(readFileSync(join(f.base,"notes/air-"+hash+".png"))).toEqual(picture);
    control.abort();
    throw Error("cancelled");
  };
  await expect(execute(f.ctx,lifetime,plan,plan.items,f.host)).rejects.toThrow("中断");
  expect(lifetime.active).toBe(false);
  expect(f.read()).toBe(before);
  expect(f.guard.state()).toBe("interrupted");
  expect(interruptionMessage(f.ctx,f.live)).toContain("核对中断的文件操作");
  f.live.active = false;
  expect(interruptionMessage(f.ctx,f.live)).toBeUndefined();
});

test("图床更新要求同一 Apple 签名团队与应用，不能通过伪造团队放宽校验", async () => {
  const { signingRequirement } = await import("./src/obsidian/images/client");
  const requirement = signingRequirement("AB12345678");
  expect(requirement).toContain('identifier "app.vorsmate.mac"');
  expect(requirement).toContain('anchor apple generic');
  expect(requirement).toContain('leaf[subject.OU] = "AB12345678"');
  for (const team of ["", "abcdefghij", 'ABCDE" or true', "AB123456789"]) {
    expect(() => signingRequirement(team)).toThrow();
  }
});

const svg = (label:string) => '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 30"><text>'+label+'</text></svg>';
const svgURL = (text:string) => "https://img.example.com/2026/"+createHash("md5").update(text).digest("hex")+".svg";
const oldSVG = svgURL(svg("旧版")), newSVG = svgURL(svg("新版"));
function svgFixture(body:string) {
  const f = fixture(body);
  f.host.fetch = async source=>{
    expect(source).toBe(oldSVG);
    f.calls.push("fetch");
    return {bytes:Buffer.from(svg("旧版")),ext:"svg"};
  };
  f.host.validateSVG = async bytes=>{
    f.calls.push("validate");
    if (bytes.includes("script")) throw Error("unsafe");
  };
  f.host.upload = async (bytes,_,permitted)=>{
    expect(permitted()).toBeTrue();
    f.calls.push("upload");
    return svgURL(bytes.toString());
  };
  return f;
}

test("SVG 首次上传、手动下载与图片引用保真，普通上传跳过本站",async()=>{
  const f=svgFixture("![[图.SVG|240]] ![图](图.SVG) ![]("+oldSVG+")");
  f.add("notes/图.SVG",Buffer.from(svg("新版")));
  const p=await f.plan();
  expect(p.items).toHaveLength(2);
  expect((await f.run(p)).written).toBe(2);
  expect(f.read()).toBe("![|240]("+newSVG+") ![图]("+newSVG+") ![]("+oldSVG+")");
  expect(f.calls).toEqual(["upload"]);
  const d=svgFixture("![图]("+oldSVG+")");
  expect((await d.run(await d.plan("download"))).written).toBe(1);
  expect(d.read()).toContain(".svg)");
});

test("SVG 新版仅改当前篇同图的嵌入，保留图注、宽度、代码示例、其他图、其他笔记和换行",async()=>{
  const other = svgURL(svg("另一张"));
  const body = "![说明|120]("+oldSVG+" \"标题\")\r\n![](<"+oldSVG+">)\r\n"+
    "示例 " + String.fromCharCode(96)+"![]("+oldSVG+")"+String.fromCharCode(96)+
    "\r\n[原文]("+oldSVG+") ![]("+other+") ![](https://other.test/old.svg)";
  const f=svgFixture(body);
  f.add("notes/archive.md",body);
  const plan=await f.plan("svg");
  expect(plan.items).toHaveLength(3);
  const draft=await openSVG(f.ctx,plan,plan.items[0],f.host);
  expect(draft.count).toBe(2);
  expect(draft.text).toBe(svg("旧版"));
  expect((await draft.publish(f.live,svg("新版"))).written).toBe(2);
  expect(f.calls).toEqual(["fetch","validate","upload"]);
  expect(f.read()).toBe(body.replace(oldSVG,newSVG).replace(oldSVG,newSVG));
  expect(readFileSync(join(f.base,"notes/archive.md"),"utf8")).toBe(body);
  expect(f.vault.getFiles()).toHaveLength(2);
  expect(f.guard.state()).toBe("idle");
});

test("不接管第三方或不规范链接，拒绝旧图错配、未改动、危险源码和新版回执错配",async()=>{
  const body="![]("+oldSVG+") ![]("+oldSVG+"?v=2) ![](https://img.example.com/not-managed.svg)";
  const f=svgFixture(body);
  const plan=await f.plan("svg");
  expect(plan.items).toHaveLength(1);
  const draft=await openSVG(f.ctx,plan,plan.items[0],f.host);
  await expect(draft.publish(f.live,draft.text)).rejects.toThrow("没有变化");
  await expect(draft.publish(f.live,svg("<script/>"))).rejects.toThrow("unsafe");
  expect(f.calls).not.toContain("upload");
  f.host.fetch=async()=>({ext:"svg",bytes:Buffer.from(svg("错图"))});
  await expect(openSVG(f.ctx,plan,plan.items[0],f.host)).rejects.toThrow("不符");
  f.host.upload=async()=>oldSVG;
  expect((await draft.publish(f.live,svg("新版"))).stopped).toContain("不符");
  expect(f.read()).toBe(body);
});

test("编辑期间切换文章、停用、并发写入或网络失败都不覆盖正文",async()=>{
  for(const change of ["switch","close","race","offline"]){
    const body="![]("+oldSVG+")";
    const f=svgFixture(body);
    const p=await f.plan("svg");
    const draft=await openSVG(f.ctx,p,p.items[0],f.host);
    if(change==="switch" || change==="close"){
      if(change==="switch") f.ctx.app.workspace.getActiveFile=()=>null;
      else f.live.active=false;
      await expect(draft.publish(f.live,svg("新版"))).rejects.toThrow();
      expect(f.calls).toEqual(["fetch"]);
    }else{
      f.host.upload=async()=>{
        if(change==="offline")throw Error("offline");
        writeFileSync(join(f.base,f.file.path),body+"用户编辑");
        return newSVG;
      };
      const result=await draft.publish(f.live,svg("新版"));
      expect(result.stopped).toBeTruthy();
      expect(result.written).toBe(0);
    }
    expect(f.read()).toBe(body+(change==="race"?"用户编辑":""));
    expect(f.guard.state()).toBe("idle");
  }
});
