// [INPUT] 宿主文件对象、共享隐私判定和星轨目录。
// [OUTPUT] 当前层、搜索、最近、排序与多选。
// [POS] 单栏导航的只读数据层，搜索不加载正文。
// [PROTOCOL] 每次刷新重建目录快照，执行操作前另行复查身份。
import type { TAbstractFile as Item, TFile, TFolder } from "obsidian";
import { catalog, type Entry } from "../../atlas/catalog";
import type { Library } from "../library";

export function folder(item: Item): item is TFolder { return "children" in item; }
export function markdown(item: Item): item is TFile {
  return !folder(item) && (item as TFile).extension === "md";
}
export function title(item: Item): string { return markdown(item) ? item.basename : item.name; }
export function current(ctx: Library, item: Item, path = item.path) {
  const vault = ctx.app.vault;
  return item.path === path && (item === vault.getRoot() ||
    (vault.getAbstractFileByPath(path) === item && ctx.privacy(path, folder(item)) !== "ignored"));
}
export function publicItem(ctx: Library, item: Item) {
  return current(ctx, item) && ctx.privacy(item.path, folder(item)) === "normal";
}

export function directory(ctx: Library) {
  const { vault, metadataCache } = ctx.app;
  const root = vault.getRoot();
  // 单次查询中同一父目录会被核对很多次。只在本次快照中复用隐私判断。
  const access = new Map<Entry, ReturnType<Library["privacy"]>>();
  function privacy(item: Entry) {
    let result = access.get(item);
    if (!result) {
      result = ctx.privacy(item.path, !!item.children);
      access.set(item, result);
    }
    return result;
  }
  const data = catalog({
    root, roots: () => root.children,
    entries: () => vault.getAllLoadedFiles().filter(e => e !== root && privacy(e) === "normal"),
    exists: e => e === root || vault.getAbstractFileByPath(e.path) === e,
    exclude: e => privacy(e) === "ignored",
    private: path => {
      const file = vault.getAbstractFileByPath(path);
      return !file || privacy(file) !== "normal";
    },
    title: e => title(e as Item),
    heading: e => {
      const file = e as Item;
      if (!markdown(file)) return "";
      const cache = metadataCache.getFileCache(file);
      return [cache?.frontmatter?.title, cache?.headings?.[0]?.heading]
        .filter(v => typeof v === "string").join(" ");
    },
  });
  return {
    children: (parent: TFolder) => data.locate(parent)?.kids?.map(n => n.entry as Item) ?? [],
    search: (term: string) => data.search(term).map(n => n.entry as Item),
  };
}

// 仅展开可见、非私密且有可见子项的根目录，避免在启动时暴露私密内容。
export function initialBranches(ctx: Library): Set<TFolder> {
  const data = directory(ctx);
  return new Set(data.children(ctx.app.vault.getRoot()).filter(folder)
    .filter(item => publicItem(ctx, item) && data.children(item).length > 0));
}

export function recent(ctx: Library): Item[] {
  const { workspace, vault } = ctx.app;
  const result = new Set<Item>();
  for (const path of workspace.getLastOpenFiles()) {
    const file = vault.getAbstractFileByPath(path);
    if (file && markdown(file) && publicItem(ctx, file)) result.add(file);
    if (result.size === 5) break;
  }
  return [...result];
}

export const sorts = { name: "名称升序", reverse: "名称降序", mtime: "最近修改", ctime: "最近创建" };
export type Sort = keyof typeof sorts;
export function sorted(items: Item[], sort: Sort, order: unknown): Item[] {
  const names = new Intl.Collator("zh-CN", { numeric: true });
  const positions = new Map<string, number>();
  if (Array.isArray(order)) order.forEach((name, i) => {
    if (typeof name === "string") positions.set(name, i);
  });
  const position = (item: Item) => positions.get(item.name) ?? items.length + positions.size;
  return items.slice().sort((a, b) => {
    const custom = position(a) - position(b);
    if (custom) return custom;
    if (folder(a) !== folder(b)) return folder(a) ? -1 : 1;
    if ((sort === "mtime" || sort === "ctime") && !folder(a)) {
      const time = (b as TFile).stat[sort] - (a as TFile).stat[sort];
      if (time) return time;
    }
    return names.compare(a.name, b.name) * (sort === "reverse" ? -1 : 1);
  });
}

export function reorder(items: Item[], selected: Item[], target: Item, after: boolean) {
  if (!items.includes(target) || selected.includes(target) || selected.some(e => !items.includes(e))) return;
  const others = items.filter(e => !selected.includes(e));
  others.splice(others.indexOf(target) + Number(after), 0, ...items.filter(e => selected.includes(e)));
  return others.map(e => e.name);
}

export class Selection {
  items = new Set<Item>();
  cursor?: Item;
  private anchor?: Item;

  reset(visible: Item[] = []) {
    this.items = new Set(visible.filter(e => this.items.has(e)));
    if (this.cursor && !visible.includes(this.cursor)) this.cursor = undefined;
    if (this.anchor && !visible.includes(this.anchor)) this.anchor = undefined;
  }

  choose(rows: Item[], item: Item, range = false, toggle = false) {
    if (!rows.includes(item)) return;
    const anchor = this.anchor ?? this.cursor ?? item;
    this.cursor = item;
    if (range && rows.includes(anchor)) {
      this.anchor = anchor;
      const a = rows.indexOf(anchor), b = rows.indexOf(item);
      this.items = new Set(rows.slice(Math.min(a, b), Math.max(a, b) + 1));
    } else {
      this.anchor = item;
      if (!toggle) this.items.clear();
      if (toggle && this.items.has(item)) this.items.delete(item);
      else this.items.add(item);
    }
  }
}

export async function excerpt(ctx: Library, item: Item) {
  if (!markdown(item) || !publicItem(ctx, item)) return;
  const path = item.path, time = item.stat.mtime;
  const text = await ctx.app.vault.cachedRead(item);
  if (time !== item.stat.mtime || path !== item.path || !publicItem(ctx, item)) return;
  const cache = ctx.app.metadataCache.getFileCache(item);
  const start = cache?.frontmatterPosition?.end.offset ?? 0;
  const body = text.slice(start, start + 1500).replace(/^---\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)/, "")
    .replace(/^#+\s+/gm, "").replace(/\s+/g, " ").trim().slice(0, 250);
  const tags = [...new Set(cache?.tags?.map(t => t.tag))].slice(0, 4);
  return { body, tags };
}
