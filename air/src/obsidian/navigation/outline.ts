// [INPUT] 聚焦目录、明确展开的文件夹和逐目录排序后的可见子项。
// [OUTPUT] 单栏可见行和上级树枝。保留真实层级，库根不绘制贯穿所有分支的竖线。
// [POS] 导航共用的显示顺序，键盘和范围选择只看可见行。
// [PROTOCOL] 收起不读取子项；用对象身份区分同名目录，不能持久化私密展开记录。
import type { TAbstractFile as Item, TFolder } from "obsidian";
import { folder } from "./model";

export type BranchRow = {
  item: Item;
  depth: number;
  rails: readonly number[];
  last: boolean;
  open: boolean;
  empty: boolean;
};

export function outline(parent: TFolder, expanded: ReadonlySet<TFolder>,
  children: (folder: TFolder) => Item[]): BranchRow[] {
  const rows: BranchRow[] = [];
  const atRoot = parent.isRoot();
  function visit(items: Item[], depth: number, rails: readonly number[]) {
    items.forEach((item, index) => {
      const last = index + 1 === items.length;
      const nested = folder(item) && expanded.has(item) ? children(item) : undefined;
      rows.push({item, depth, rails, last, open: !!nested, empty: nested?.length === 0});
      if (nested?.length) {
        const continues = !last && !(atRoot && depth === 0);
        visit(nested, depth + 1, continues ? [...rails, depth] : rails);
      }
    });
  }
  visit(children(parent), 0, []);
  return rows;
}

// 定位只展开通向目标的分支。聚焦目录之外的文件从库根开始定位。
export function revealPath(parent: TFolder, file: Item): TFolder[] | undefined {
  const path: TFolder[] = [];
  for (let p = file.parent; p; p = p.parent) {
    if (p === parent) return path.reverse();
    path.push(p);
  }
}
