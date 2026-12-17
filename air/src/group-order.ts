// [INPUT]: 收藏分组与编辑草稿中的两个分组下标。
// [OUTPUT]: 旧清单和导出文件的顺序键、草稿内的整组交换。
// [POS]: 浏览器分组规则，无界面事件或存储写入。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";

// The occurrence distinguishes two imported groups with the same title.
export function groupKeys(groups: BookmarkBundle["lists"]): string[] {
  const occurrences = new Map<string, number>();
  return groups.map(({ title }) => {
    const n = occurrences.get(title) ?? 0;
    occurrences.set(title, n + 1);
    return JSON.stringify([title, n]);
  });
}

export function swapGroups({ lists }: BookmarkBundle, from: number, to: number) {
  if (!lists[from] || !lists[to] || from === to) return;
  [lists[from], lists[to]] = [lists[to], lists[from]];
}
