// [INPUT]: 当前草稿、网站文本和界面选中的位置。
// [OUTPUT]: 网址校验、网站移动和可按原安装流程导入的快照。
// [POS]: 浏览器收藏编辑规则。不访问宿主存储。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";
import { groupKeys } from "./group-order";

type Site = BookmarkBundle["lists"][number]["items"][number];

export function siteAddress(input: string): string {
  const text = input.trim();
  const scheme = /^[a-z][a-z\d+.-]*:/i;
  const hostPort = /^(?:localhost|[^/:?#]+\.[^/:?#]+):\d+(?:[/?#]|$)/;
  const explicit = scheme.test(text) && !hostPort.test(text);
  const url = URL.parse(explicit ? text : "https://" + text);
  if (!url || !text || /[\r\n\\]/.test(text) || text.startsWith("/")
      || (explicit && !/^https?:\/\//i.test(text)) || url.username || url.password) {
    throw new Error("请输入有效的 HTTP 或 HTTPS 网址，不能包含账号或密码。");
  }
  return url.href;
}

// 位置按移动后的列表计算，重复名称和重复网址均按原位置区分。
export function putSite(draft: BookmarkBundle, from: number, index: number, to: number, at: number, site: Site) {
  if (index >= 0) draft.lists[from].items.splice(index, 1);
  draft.lists[to].items.splice(at, 0, site);
}

export function exportCollection({ lists }: BookmarkBundle): string {
  return JSON.stringify({ lists, groupOrder: groupKeys(lists) }, null, 2);
}
