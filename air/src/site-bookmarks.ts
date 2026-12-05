// [INPUT]: 当前安装的本机网站清单。
// [OUTPUT]: 规范化分组及公开默认站点。
// [POS]: Air 新标签页读取收藏的入口。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import defaults from "./default-bookmarks.json";
import type { BookmarkBundle } from "./types";

export function readSites(value: unknown): BookmarkBundle {
  if (!value || typeof value !== "object" || !("lists" in value) || !Array.isArray(value.lists)) {
    throw new Error("无法读取网站收藏");
  }
  const lists: BookmarkBundle["lists"] = [];
  for (const list of value.lists) {
    if (typeof list?.title !== "string" || !Array.isArray(list.items)) continue;
    const items: BookmarkBundle["lists"][number]["items"] = [];
    for (const item of list.items) {
      if (typeof item?.name !== "string" || !item.name.trim() || typeof item.url !== "string") continue;
      const url = URL.parse(item.url);
      if (url && ["http:", "https:"].includes(url.protocol)) items.push({ name: item.name.trim(), url: url.href });
    }
    if (items.length) lists.push({ title: list.title.trim(), items });
  }
  return { lists };
}

export const defaultBookmarks: BookmarkBundle = defaults;

export async function loadBrowserBookmarks(): Promise<BookmarkBundle> {
  const response = await fetch("./bookmarks.json", { cache: "no-store" });
  if (response.status === 404) return defaultBookmarks;
  if (!response.ok) throw new Error("无法读取网站收藏");
  return readSites(await response.json());
}
