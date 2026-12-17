// [INPUT]: 安装目录的初始清单、旧分组顺序及本机编辑过的收藏。
// [OUTPUT]: 按显示顺序读取收藏，在同源锁内核对并保存修改。
// [POS]: 浏览器收藏的持久化边界。首次编辑后清单和顺序一起保存。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import defaults from "./default-bookmarks.json";
import { GROUP_ORDER } from "./browser-migration";
import { groupKeys } from "./group-order";
import type { BookmarkBundle } from "./types";
import { applySavedOrder } from "./utils";

export const COLLECTION = "air.bookmarks.v1";
export const defaultBookmarks: BookmarkBundle = defaults;

// 无法完整读取时不允许用部分清单覆盖原件。保留用户创建的空组。
export function readSites(value: unknown): BookmarkBundle {
  const invalid = new Error("无法读取网站收藏");
  if (!value || typeof value !== "object" || !("lists" in value) || !Array.isArray(value.lists)) throw invalid;
  const lists: BookmarkBundle["lists"] = [];
  for (const list of value.lists) {
    if (typeof list?.title !== "string" || !Array.isArray(list.items)) throw invalid;
    const items: BookmarkBundle["lists"][number]["items"] = [];
    for (const item of list.items) {
      if (typeof item?.name !== "string" || !item.name.trim() || typeof item.url !== "string") throw invalid;
      const url = URL.parse(item.url);
      if (!url || !["http:", "https:"].includes(url.protocol)) throw invalid;
      items.push({ name: item.name.trim(), url: url.href });
    }
    lists.push({ title: list.title.trim(), items });
  }
  return { lists };
}

export async function loadBrowserBookmarks(): Promise<BookmarkBundle> {
  const response = await fetch("./bookmarks.json", { cache: "no-store" });
  if (response.status === 404) return defaultBookmarks;
  if (!response.ok) throw new Error("无法读取网站收藏");
  return readSites(await response.json());
}

type Store = Pick<Storage, "getItem">;
export type Collection = {
  bundle: BookmarkBundle;
  raw: string | null;
  order: string | null;
  keys: string[];
};

export function readCollection(storage: Store, seed: BookmarkBundle | null): Collection {
  const raw = storage.getItem(COLLECTION);
  if (raw !== null) {
    const bundle = readSites(JSON.parse(raw));
    return { bundle, raw, order: null, keys: groupKeys(bundle.lists) };
  }
  if (!seed) throw new Error("无法读取初始收藏");
  const order = storage.getItem(GROUP_ORDER);
  let saved: unknown;
  try { saved = JSON.parse(order ?? "[]"); } catch { saved = []; }
  const source = groupKeys(seed.lists);
  const keys = applySavedOrder(source, Array.isArray(saved) ? saved : []);
  const byKey = new Map(source.map((key, i) => [key, seed.lists[i]]));
  const lists = keys.map(key => byKey.get(key)!);
  return { bundle: { lists }, raw, order, keys };
}

export function isCurrent(storage: Store, base: Collection): boolean {
  return storage.getItem(COLLECTION) === base.raw
    && (base.raw !== null || storage.getItem(GROUP_ORDER) === base.order);
}

// 普通交换只更新旧排序，避免把尚未编辑的安装清单固定成本机快照。
export function saveCollection(base: Collection, bundle: BookmarkBundle, swapKeys?: string[]): Promise<void> {
  return navigator.locks.request(COLLECTION, () => {
    if (!isCurrent(localStorage, base)) throw new Error("其他窗口已修改收藏。可先导出草稿，再取消并重新打开编辑。");
    const order = base.raw === null ? swapKeys : undefined;
    const key = order ? GROUP_ORDER : COLLECTION;
    const value = JSON.stringify(order ?? readSites(bundle));
    localStorage.setItem(key, value);
    if (localStorage.getItem(key) !== value) throw new Error("无法确认收藏已保存");
  });
}
