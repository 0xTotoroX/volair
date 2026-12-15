// [INPUT] 点击时捕获的对象和路径、用户确认后的意图、共享写入守卫。
// [OUTPUT] 通过 Vault 和 FileManager 完成单次或批量文件变更。
// [POS] 导航唯一的库内写入口。校验拒绝无副作用，写入中断留标记。
// [PROTOCOL] 等待后复核身份，整批与链接更新共用一次 guard.run。
import type { TAbstractFile as Item, TFolder } from "obsidian";
import type { Library } from "../library";
import { current, folder, markdown } from "./model";

type Lifetime = { readonly active: boolean };
export function capture<T extends Item>(item: T) { return { item, path: item.path }; }
type Target<T extends Item = Item> = ReturnType<typeof capture<T>>;
export type Change =
  | { kind: "note" | "folder"; parent: Target<TFolder>; name: string }
  | { kind: "rename"; source: Target; name: string }
  | { kind: "move"; sources: Target[]; parent: Target<TFolder> }
  | { kind: "trash"; sources: Target[] };

type Step = { source?: Target; parent?: Target<TFolder>; to?: string; directory: boolean };
type Result = { error: string } | { changed: Item[] };
const stale = "文件或目录已变化，请重新选择。";
const conflict = "目标目录已有同名项，请换一个名称。";
const unindexed = "目录含未索引或未知的隐藏项，无法安全操作。请检查目录后重试。";
const protectedItem = "操作涉及隐藏项或会移除私密保护，已阻止。";
const key = (path: string) => path.normalize("NFC").toLowerCase();
const join = (parent: TFolder, name: string) => parent.isRoot() ? name : parent.path + "/" + name;

function plan(change: Change): Step[] {
  if (change.kind === "trash") return change.sources.map(source => ({ source, directory: folder(source.item) }));
  if (change.kind === "move") return change.sources.map(source => ({
    source, parent: change.parent, to: join(change.parent.item, source.item.name), directory: folder(source.item),
  }));
  const name = change.name.trim();
  if (!name || name.startsWith(".") || /[. ]$|[\\/:*?"<>|\u0000-\u001f]/.test(name)) return [];
  if (change.kind === "rename") {
    const parent = change.source.item.parent;
    if (!parent) return [];
    const file = change.source.item;
    const renamed = markdown(file) && !/\.md$/i.test(name) ? name + ".md" : name;
    return [{ source: change.source, parent: capture(parent), to: join(parent, renamed), directory: folder(file) }];
  }
  const filename = change.kind === "note" && !/\.md$/i.test(name) ? name + ".md" : name;
  return [{ parent: change.parent, to: join(change.parent.item, filename), directory: change.kind === "folder" }];
}

function permitted(ctx: Library, item: Item, to?: string): boolean {
  const from = ctx.privacy(item.path, folder(item));
  if (from === "ignored" || !current(ctx, item)) return false;
  if (to) {
    const dest = ctx.privacy(to, folder(item));
    if (dest === "ignored" || (from === "private" && dest !== "private")) return false;
  }
  return !folder(item) || item.children.every(e => permitted(ctx, e, to && to + "/" + e.name));
}

function validate(ctx: Library, steps: Step[]): string | undefined {
  const seen = new Set<string>();
  for (const { source, parent, to, directory } of steps) {
    if (source) {
      const { item, path } = source;
      if (!item.parent || !current(ctx, item, path)) return stale;
      if (steps.some(s => s.source !== source && s.source && path.startsWith(s.source.path + "/")))
        return "请只选择上级目录或其中的项目。";
      if (to && key(to).startsWith(key(path) + "/")) return "不能把目录移入自身或子目录。";
      if (!permitted(ctx, item, to)) return protectedItem;
    }
    if (!parent || !to) continue;
    if (!current(ctx, parent.item, parent.path)) return stale;
    if (ctx.privacy(to, directory) === "ignored") return protectedItem;
    if (seen.has(key(to)) || parent.item.children.some(e => key(e.path) === key(to))) return conflict;
    seen.add(key(to));
  }
}

// Obsidian 的目录树可能略过点文件或尚未索引的子项。不能用目录操作间接处理它们。
async function indexed(ctx: Library, item: Item, scope: Lifetime): Promise<boolean> {
  if (!scope.active || !folder(item)) return scope.active;
  const list = await ctx.app.vault.adapter.list(item.path);
  // 只跳过当前目录的 Finder 元数据文件，不忽略同名文件夹或其他点文件。
  const finder = item.path + "/.DS_Store";
  const paths = new Set([...list.files, ...list.folders]);
  if (list.files.includes(finder) && !list.folders.includes(finder) &&
    !item.children.some(child => child.path === finder)) paths.delete(finder);
  if (paths.size !== item.children.length) return false;
  for (const child of item.children) {
    if (!paths.has(child.path) || (folder(child) && !await indexed(ctx, child, scope))) return false;
  }
  return true;
}

// 先记录改名前后的路径。移动目录要包含后代和所有引用这些文件的笔记。
function affected(ctx: Library, steps: Step[]) {
  const targets = new Set<string>();
  function collect(item: Item, to?: string) {
    targets.add(item.path);
    if (to) targets.add(to);
    if (folder(item)) for (const child of item.children) collect(child, to && to + "/" + child.name);
  }
  for (const { source, to } of steps) {
    if (source) collect(source.item, to);
    else if (to) targets.add(to);
  }
  const paths = new Set(targets);
  const cache = ctx.app.metadataCache;
  const rename = steps.some(step => step.source && step.to);
  function relevant(path: string) {
    if (paths.has(path)) return true;
    if (rename && Object.keys(cache.resolvedLinks?.[path] ?? {}).some(dest => targets.has(dest))) {
      paths.add(path);
      return true;
    }
    return false;
  }
  if (rename) Object.keys(cache.resolvedLinks ?? {}).forEach(relevant);
  const clean: (paths?: ReadonlySet<string>) => Promise<boolean> = ctx.editorsClean;
  return { relevant, saved: () => clean(paths) };
}

async function check(ctx: Library, scope: Lifetime, steps: Step[], saved: () => Promise<boolean>) {
  try {
    const issue = validate(ctx, steps);
    if (issue) return issue;
    for (const step of steps) {
      if (!scope.active) return stale;
      if (step.source && !await ctx.app.vault.adapter.exists(step.source.path)) return stale;
      if (step.to && await ctx.app.vault.adapter.exists(step.to)) return conflict;
      if (step.source && !await indexed(ctx, step.source.item, scope)) return unindexed;
    }
    if (!scope.active || !await saved()) return "请等待编辑器保存后重试。";
    const first = steps[0];
    if (first.to && await ctx.app.vault.adapter.exists(first.to)) return conflict;
    return scope.active ? validate(ctx, steps) : stale;
  } catch { return "无法核对目录或编辑器，请稍后重试。"; }
}

// renameFile 可能引起其他笔记延迟改写。先监听，再提交，最后等连续静默及编辑器回读。
// 宿主没有全局链接任务完成事件，超时或回读失败时保留中断保护。
function watchLinks(ctx: Library, affectedFiles: ReturnType<typeof affected>) {
  const vault = ctx.app.vault;
  let version = 0;
  const bump = (file: Item, oldPath?: string) => {
    if (affectedFiles.relevant(file.path) || (oldPath && affectedFiles.relevant(oldPath))) version++;
  };
  const refs = [vault.on("rename", bump), vault.on("modify", bump)];
  return {
    close() { refs.forEach(ref => vault.offref(ref)); },
    async settle() {
      const start = Date.now();
      while (Date.now() - start < 10000) {
        const before = version;
        await new Promise(resolve => setTimeout(resolve, 450));
        if (before === version && Date.now() - start >= 900 && await affectedFiles.saved() && before === version) return;
      }
      throw Error("链接更新未能确认");
    },
  };
}

export async function changeFiles(ctx: Library, scope: Lifetime, change: Change): Promise<Result> {
  if (!scope.active) return { error: stale };
  const steps = plan(change);
  if (!steps.length) return { error: "请输入有效的单层名称。" };
  const invalid = validate(ctx, steps);
  if (invalid) return { error: invalid };
  const { vault, fileManager } = ctx.app;
  return ctx.guard.run("navigation", scope, async (): Promise<Result> => {
    const files = affected(ctx, steps);
    const problem = await check(ctx, scope, steps, files.saved);
    if (problem || !scope.active) return { error: problem || stale };
    const changed: Item[] = [];
    const links = change.kind === "rename" || change.kind === "move" ? watchLinks(ctx, files) : undefined;
    try {
      for (const [i, step] of steps.entries()) {
        const { source, parent, to, directory } = step;
        if (i && source && !await vault.adapter.exists(source.path)) throw Error(stale);
        if (i && source && directory && !await indexed(ctx, source.item, scope)) throw Error(unindexed);
        if (i && to && await vault.adapter.exists(to)) throw Error(conflict);
        const issue = validate(ctx, [step]);
        if (!scope.active || issue) {
          if (i) throw Error(stale);
          return { error: issue || stale };
        }
        if (source && !to) {
          await vault.trash(source.item, false);
          if (vault.getAbstractFileByPath(source.path)) throw Error(stale);
          continue;
        }
        if (!to || !parent) throw Error(stale);
        let result: Item;
        if (source) {
          await fileManager.renameFile(source.item, to);
          result = source.item;
        } else {
          result = directory ? await vault.createFolder(to) : await vault.create(to, "");
        }
        if (!current(ctx, result, to) || result.parent !== parent.item) throw Error(stale);
        changed.push(result);
      }
      await links?.settle();
      for (const [i, { source, to, parent }] of steps.entries()) {
        if (source && (vault.getAbstractFileByPath(source.path) || await vault.adapter.exists(source.path)))
          throw Error(stale);
        if (to && (!await vault.adapter.exists(to) || !current(ctx, changed[i], to) ||
          changed[i].parent !== parent?.item)) throw Error(stale);
      }
      return { changed };
    } finally { links?.close(); }
  });
}
