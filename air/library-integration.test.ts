// [INPUT] 合成笔记、受控宿主、真实本地双仓与三个模块的业务入口。
// [OUTPUT] 同步过程中远端不可观察到半次笔记写入。
// [POS] 不需要凭据、网络、日常仓库或 Obsidian。
// [PROTOCOL] 既核对最终树，也核对历史中的全部中间提交。
import { test, expect } from "bun:test";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { VaultGuard } from "./src/obsidian/vault-guard";
import { SyncEngine } from "./src/obsidian/sync/engine";
import { capture, changeFiles } from "./src/obsidian/navigation/changes";
import { execute, preview } from "./src/obsidian/images/workflow";
import type { Library } from "./src/obsidian/library";

const pixel = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=", "base64");
const initial = "![样例](https://example.org/fixture.png)\n";
const note = "Note.md";
function fixture(dir: string) {
  const root = join(dir, "lab"), remote = join(dir, "upstream.git");
  const file = (s: string) => join(root, s);
  // 即使在 Git hook 或有全局 URL 重写的环境中执行，也只能写测试目录。
  const env = { PATH: "/usr/bin:/bin", HOME: dir, GIT_CONFIG_NOSYSTEM: "1",
    GIT_CONFIG_GLOBAL: "/dev/null", GIT_ALLOW_PROTOCOL: "file" };
  const run = (cwd: string, ...args: string[]) => execFileSync("/usr/bin/git", args,
    { cwd, encoding:"utf8", stdio:["ignore","pipe","pipe"],env }).trim();
  const git = (...args: string[]) => run(root,...args);
  const server = (...args: string[]) => run(remote,...args);
  mkdirSync(root);
  run(dir,"init","--bare","-b","main",remote);
  git("init","-b","main");
  git("config","user.name","Test");
  git("config","user.email","test@example.invalid");
  git("config","commit.gpgSign","false");
  git("config","core.hooksPath","/dev/null");
  git("remote","add","origin",remote);
  writeFileSync(file(note),initial);
  writeFileSync(file("Index.md"),"[[Note]]\n");
  git("add","-A"); git("commit","-m","seed"); git("push","-u","origin","main");
  const guard = new VaultGuard(()=>root,join(dir,"locks"));
  const scope = {active:true};
  const engine = new SyncEngine({root,guard,scope,editorsClean:async()=>true,legacyEnabled:()=>false,store:join(dir,"owner")});

  const parent = {path:"/",isRoot:()=>true,children:[] as any[]};
  const source = {name:note,path:note,extension:"md",parent};
  parent.children.push(source);
  const start = Promise.withResolvers<void>(), release = Promise.withResolvers<void>();
  const wait = async () => { start.resolve(); await release.promise; };
  const vault = {
    adapter:{ getBasePath:()=>root, exists:async(s:string)=>existsSync(file(s)) },
    getRoot:()=>parent,
    getAbstractFileByPath:(path:string)=>path===source.path?source:null,
    on:()=>({}),offref:()=>{},
    read:async()=>readFileSync(file(source.path),"utf8"),
    async createBinary(path:string, bytes:ArrayBuffer) {writeFileSync(file(path),Buffer.from(bytes));await wait();},
    async process(_f:unknown, edit:(s:string)=>string) {writeFileSync(file(note),edit(await vault.read()));},
  };
  const ctx = {guard, privacy:()=>"normal", editorsClean:async()=>true,app:{vault,metadataCache:{resolvedLinks:{"Index.md":{[note]:1}}},
    workspace:{getActiveFile:()=>source,getLeavesOfType:()=>[]},
    fileManager:{async renameFile(obj:typeof source,to:string) {
      renameSync(file(obj.path),file(to));obj.path=obj.name=to;
      await wait();
      writeFileSync(file("Index.md"),"[[New]]\n");
    }},
  }} as unknown as Library;
  return {scope,guard,git,server,engine,ctx,source,start,release};
}

for (const mode of ["images","navigation","interrupt"] as const) {
  test("提交树不能包含中间状态 · "+mode,async()=>{
    const dir=mkdtempSync(join(tmpdir(),"air-atomic-"));
    const home = process.env.HOME;
    process.env.HOME = dir;
    try {
      await verify(dir, mode);
    } finally {
      if (home === undefined) delete process.env.HOME;
      else process.env.HOME = home;
      rmSync(dir,{recursive:true,force:true});
    }
  },20000);
}

async function verify(dir: string, mode: "images" | "navigation" | "interrupt") {
  const {scope,guard,git,server,engine,ctx,source,start,release}=fixture(dir);
  try {
    const before=git("rev-parse","HEAD"), key=(await engine.inspect()).key;
    expect(key).toBeTruthy();
    const host={fetch:async()=>({bytes:pixel,ext:"png"}),upload:async()=>{throw Error()},status:async()=>{throw Error()}};
    const writing=(async()=>{
      if (mode==="navigation") return changeFiles(ctx,scope,{kind:"rename",source:capture(source as any),name:"New.md"});
      const plan=await preview(ctx,scope,source as any,"download",host);
      if(plan.items.length!==1)throw Error("图片预览未命中");
      return execute(ctx,scope,plan,plan.items,host);
    })();
    await Promise.race([start.promise,writing.then(x=>{throw Error("未到写入点 "+JSON.stringify(x));})]);
    expect(guard.state()).toBe("busy");
    const syncing=engine.run(key);
    await Bun.sleep(120);
    expect(git("rev-parse","HEAD")).toBe(before);
    expect(git("diff","--cached","--name-only")).toBe("");
    expect(server("rev-parse","main")).toBe(before);
    if(mode==="interrupt") (ctx.app.vault as any).process=async()=>{throw Error("模拟断电")};
    release.resolve();
    if(mode==="interrupt"){
      await expect(writing).rejects.toThrow();
      expect((await syncing).state).toBe("interrupted");
      expect((await engine.run(key)).state).toBe("interrupted");
      expect(server("rev-parse","main")).toBe(before);
      expect(git("rev-parse","HEAD")).toBe(before);
      return;
    }
    const done=await writing;
    expect("written" in done ? done.written : "changed" in done ? done.changed.length : 0).toBe(1);
    expect((await syncing).state).toBe("synced");
    expect(server("rev-list","--count",before+"..main")).toBe("1");
    expect(server("rev-parse","main")).toBe(git("rev-parse","HEAD"));
    if(mode==="navigation"){
      expect(server("show","main:Index.md")).toBe("[[New]]");
      expect(server("show","main:New.md")).toBe(initial.trim());
      expect(server("ls-tree","--name-only","main",note)).toBe("");
    }else{
      const attachment=server("ls-tree","--name-only","main").split("\n").find(s=>s.endsWith(".png"));
      expect(attachment).toBeTruthy();
      expect(server("show","main:Note.md")).toContain(attachment!);
      expect(server("rev-parse","main:"+attachment)).toBe(git("hash-object",attachment!));
    }
  } finally { release.resolve();engine.close(); }
}
