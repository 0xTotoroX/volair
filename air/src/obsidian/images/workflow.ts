// [INPUT] 用户确认的快照和逐项选择、共享库上下文及图床接口。
// [OUTPUT] 逐项结果和一次带原文复核的改写。
// [POS] 文件菜单与命令共用，网络和文件操作均可替换测试。
// [PROTOCOL] 从首次写入到正文回读只能进入一次 guard。附件写入后中断必须抛出。
import { createHash } from "node:crypto";
import { constants } from "node:fs";
import { open, realpath } from "node:fs/promises";
import { join, posix } from "node:path";
import type { FileSystemAdapter, MarkdownView, TFile } from "obsidian";
import { applyEdits, type Edit } from "../image-size";
import type { Library } from "../library";
import { digest, ImageError, maxBytes, objectKey, type Client, type Picture, type Target } from "./client";
import { scan, rewrite, type ImageRef } from "./markdown";

export type Mode = "upload" | "download" | "svg";
type Scope = { readonly active:boolean };
type Local = { file:TFile; path:string; hash:string };
export type Item = { ref:ImageRef; local?:Local };
export type Plan = { mode:Mode; file:TFile; path:string; text:string; target?:Target; items:Item[];
  current:()=>boolean };
const changed = "笔记、选区或权限已变化。请重新预览。";
function allowed(ctx:Library, path:string) {
  return !path.split("/").some(p => !p || p.startsWith(".")) && ctx.privacy(path) === "normal";
}

async function checkedPath(ctx:Library, path:string) {
  if (!allowed(ctx,path)) throw new ImageError(changed);
  const root = await realpath((ctx.app.vault.adapter as FileSystemAdapter).getBasePath());
  const disk = join(root,path);
  if ((await realpath(disk)).normalize("NFC") !== disk.normalize("NFC")) throw new ImageError(changed);
  return disk;
}

async function readLocal(ctx:Library, path:string) {
  const handle = await open(await checkedPath(ctx,path),constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.nlink !== 1 || stat.size > maxBytes || !stat.size) throw new ImageError("请核对原图及大小。");
    const data = Buffer.alloc(stat.size);
    let count = 0;
    while (count < data.length) {
      const {bytesRead} = await handle.read(data,count,data.length-count,count);
      if (!bytesRead) throw new ImageError(changed);
      count += bytesRead;
    }
    if ((await handle.stat()).size !== data.length) throw new ImageError(changed);
    return data;
  } finally { await handle.close(); }
}

function resolve(ctx:Library, path:string, ref:ImageRef) {
  const {vault,metadataCache} = ctx.app;
  const src = ref.source;
  const file = metadataCache.getFirstLinkpathDest(src,path);
  if (!file || !allowed(ctx,file.path) || !/\.(png|jpe?g|gif|webp|svg)$/i.test(file.path)) return;
  const relative = posix.join(posix.dirname(path),src);
  if (relative.startsWith("../")) return;
  if (src.startsWith("./") || src.startsWith("../")) return relative === file.path ? file : undefined;
  const suffix = "/" + src.toLowerCase();
  const matches = vault.getFiles().filter(f => ("/" + f.path.toLowerCase()).endsWith(suffix));
  if (matches.length === 1 && matches[0] === file) return file;
}

function editors(ctx:Library,file:TFile) {
  return ctx.app.workspace.getLeavesOfType("markdown").map(l => l.view as MarkdownView)
    .filter(v => v.file === file && v.getMode() === "source");
}

export async function preview(ctx:Library,scope:Scope,file:TFile,mode:Mode,host:Client):Promise<Plan> {
  const {vault,workspace} = ctx.app;
  const path = file.path;
  if (!scope.active || file.extension !== "md" || !allowed(ctx,path)) throw new ImageError("这篇笔记不允许处理图片。");
  const active = workspace.getActiveFile();
  const views = editors(ctx,file).map(view => ({view,editor:view.editor,selection:JSON.stringify(view.editor.listSelections())}));
  await checkedPath(ctx,path);
  const text = (await vault.read(file)).replace(/\r\n/g,"\n");
  const current = () => {
    const now = editors(ctx,file);
    return scope.active && file.path === path && allowed(ctx,path) && vault.getAbstractFileByPath(path) === file &&
      active === workspace.getActiveFile() && now.length === views.length &&
      views.every(({view,editor,selection}) => now.includes(view) && view.editor === editor &&
        editor.getValue() === text && JSON.stringify(editor.listSelections()) === selection);
  };
  if (!current()) throw new ImageError(changed);
  if (mode === "svg" && active !== file) throw new ImageError("请打开要修改的笔记。");
  const target = mode === "download" ? undefined : await host.status();
  const items:Item[] = [];
  const locals = new Map<TFile,Local>();
  for (const ref of scan(text)) {
    if (!current()) throw new ImageError(changed);
    if (mode === "svg") {
      if (!ref.remote || !ref.source.endsWith(".svg")) continue;
      try { objectKey(ref.source,target!.domain); }
      catch { continue; }
      items.push({ref});
    } else if (ref.remote) {
      if (new URL(ref.source).hostname !== target?.domain) items.push({ref});
    } else if (mode === "upload") {
      const source = resolve(ctx,path,ref);
      if (!source) continue;
      try {
        const saved = locals.get(source) ?? {file:source,path:source.path,hash:digest(await readLocal(ctx,source.path))};
        locals.set(source,saved);
        items.push({ref,local:saved});
      } catch { /* 不向预览暴露不可读取的路径。 */ }
    }
  }
  if (!current()) throw new ImageError(changed);
  return {file,path,text,target,mode,items,current};
}

async function unchanged(ctx:Library,plan:Plan) {
  if (!plan.current()) return false;
  await checkedPath(ctx,plan.path);
  return (await ctx.app.vault.read(plan.file)).replace(/\r\n/g,"\n") === plan.text && plan.current();
}

async function original(ctx:Library,plan:Plan,item:Item,host:Client) {
  const {ref,local} = item;
  if (!local) return (await host.fetch(ref.source)).bytes;
  const data = await readLocal(ctx,local.path);
  if (local.file.path !== local.path || resolve(ctx,plan.path,ref) !== local.file || digest(data) !== local.hash) {
    throw new ImageError("原图已变化，请重新预览。");
  }
  return data;
}

// 同目录内使用内容摘要。若同名文件内容不一致，选择下一空位，不接管同名文件。
async function downloadPath(ctx:Library,plan:Plan,picture:Picture) {
  const {vault} = ctx.app;
  const hash = digest(picture.bytes);
  for (let index = 0; index < 100; index++) {
    const name = "air-" + hash + (index ? "-" + index : "") + "." + picture.ext;
    const path = posix.join(posix.dirname(plan.path),name);
    if (!allowed(ctx,path)) throw new ImageError(changed);
    if (!(await vault.adapter.exists(path)) && !vault.getAbstractFileByPath(path)) return {path,name,create:true};
    if (vault.getAbstractFileByPath(path) && (await readLocal(ctx,path).catch(()=>null))?.equals(picture.bytes)) {
      return {path,name,create:false};
    }
  }
  throw new ImageError("无法分配附件名。");
}

export function interruptionMessage(ctx:Library,scope:Scope):string | undefined {
  if (scope.active && ctx.guard.state() === "interrupted") {
    return "图片操作未完成，中断保护已生效。请核对笔记和附件，再运行「核对中断的文件操作」。";
  }
}

export type Report = { written:number; failures:string[]; stopped?:string };
// 只允许已绑定图床的内容地址。先核对旧图，再让同篇笔记的同一组引用共享一次发布。
function verifySVG(url:string, bytes:Buffer, target:Target) {
  const key = objectKey(url,target.domain);
  const name = createHash("md5").update(bytes).digest("hex") + ".svg";
  if (!key.endsWith("/" + name)) throw new ImageError("SVG 内容与链接不符，已停止改写。");
}

export async function openSVG(ctx:Library,plan:Plan,item:Item,host:Client) {
  if (plan.mode !== "svg" || !plan.items.includes(item) || !(await unchanged(ctx,plan))) throw new ImageError(changed);
  const source = item.ref.source;
  const original = await host.fetch(source);
  if (original.ext !== "svg" || !(await unchanged(ctx,plan))) throw new ImageError(changed);
  verifySVG(source,original.bytes,plan.target!);
  const items = plan.items.filter(i=>i.ref.source===source);
  const text = original.bytes.toString("utf8");
  return {
    text, count:items.length,
    async publish(scope:Scope, edited:string) {
      const bytes = Buffer.from(edited,"utf8");
      if (bytes.equals(original.bytes)) throw new ImageError("SVG 没有变化。");
      if (!scope.active || !(await unchanged(ctx,plan))) throw new ImageError(changed);
      await host.validateSVG(bytes);
      return run(ctx,scope,plan,items,host,bytes);
    }
  };
}

export async function execute(ctx:Library,scope:Scope,plan:Plan,items:Item[],host:Client):Promise<Report> {
  if (plan.mode === "svg") throw new ImageError("请先选择要编辑的 SVG。");
  return run(ctx,scope,plan,items,host);
}

async function run(ctx:Library,scope:Scope,plan:Plan,items:Item[],host:Client,revision?:Buffer):Promise<Report> {
  const report:Report = {written:0,failures:[]};
  const requested = new Set(items);
  const selected = plan.items.filter(i => requested.has(i));
  if (!selected.length || !scope.active) return report;
  const {vault} = ctx.app;
  await ctx.guard.run("images",scope,async () => {
    let touched = false;
    const edits:Edit[] = [];
    const reused = new Map<string,string>();
    const attachments = new Map<string,string>();
    try {
      if (revision) {
        if (!await unchanged(ctx,plan)) throw new ImageError(changed);
        const destination = await host.upload(revision,plan.target!,plan.current);
        verifySVG(destination,revision,plan.target!);
        if (destination === selected[0].ref.source) throw new ImageError("未生成新版链接。");
        for (const item of selected) edits.push(rewrite(item.ref,destination));
      } else for (const item of selected) {
        if (!await unchanged(ctx,plan)) throw new ImageError(changed);
        const {ref,local} = item;
        const key = local ? "file:" + local.path : ref.source;
        let destination = reused.get(key);
        let pending: {picture:Picture; path:string} | undefined;
        try {
          if (!destination && plan.mode === "upload") {
            const bytes = await original(ctx,plan,item,host);
            if (!await unchanged(ctx,plan)) throw new ImageError(changed);
            const permitted = () => plan.current() && (!local ||
              (local.file.path === local.path && resolve(ctx,plan.path,ref) === local.file));
            if (!permitted()) throw new ImageError(changed);
            destination = await host.upload(bytes,plan.target!,permitted);
          } else if (!destination) {
            const picture = await host.fetch(ref.source);
            if (!plan.current()) throw new ImageError(changed);
            const slot = await downloadPath(ctx,plan,picture);
            destination = "./" + slot.name;
            if (slot.create) pending = {picture,path:slot.path};
            attachments.set(slot.path,digest(picture.bytes));
          }
        } catch (error) {
          report.failures.push("第 " + ref.row + " 行 · " + (error instanceof ImageError ? error.message : "处理失败。"));
          continue;
        }
        if (!await unchanged(ctx,plan)) throw new ImageError(changed);
        if (pending) {
          if (!allowed(ctx,pending.path)) throw new ImageError(changed);
          touched = true;
          await vault.createBinary(pending.path,Uint8Array.from(pending.picture.bytes).buffer);
          if (!plan.current()) throw new ImageError(changed);
        }
        reused.set(key,destination);
        edits.push(rewrite(ref,destination));
      }
      if (!edits.length) return;
      for (const [path,hash] of attachments) {
        if (digest(await readLocal(ctx,path)) !== hash) throw new ImageError(changed);
      }
      for (const item of selected) {
        if (item.local && reused.has("file:" + item.local.path)) await original(ctx,plan,item,host);
      }
      if (!await unchanged(ctx,plan)) throw new ImageError(changed);
      let expected:string | undefined;
      await vault.process(plan.file,raw => {
        const next = applyEdits(raw,plan.text,edits);
        if (!next || !plan.current() || [...attachments.keys()].some(path => !allowed(ctx,path))
          || selected.some(item=>item.local && reused.has("file:" + item.local.path) &&
            (item.local.path !== item.local.file.path || resolve(ctx,plan.path,item.ref) !== item.local.file))) {
          throw new ImageError(changed);
        }
        touched = true;
        expected = next;
        return next;
      });
      if (!scope.active || plan.file.path !== plan.path || vault.getAbstractFileByPath(plan.path) !== plan.file ||
        await vault.read(plan.file) !== expected || !scope.active) throw new ImageError(changed);
      report.written = edits.length;
    } catch (error) {
      if (touched) throw new ImageError("写入中断，请核对笔记和附件，再解除同步保护。");
      report.stopped = error instanceof ImageError ? error.message : changed;
    }
  });
  if (!scope.active || plan.file.path !== plan.path || vault.getAbstractFileByPath(plan.path) !== plan.file) {
    report.stopped = changed;
  }
  return report;
}
