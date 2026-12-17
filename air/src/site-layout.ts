// [INPUT]: 同一份分组清单、站点图标和可选的编辑控件。
// [OUTPUT]: 首页、编辑区和拖动预览共用的标题、列表和首组结构。
// [POS]: 只负责显示。编辑动作由 site-editor 提供。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";
import { el } from "./utils";

export type SiteMark = (name: string, url: string, featured: boolean) => HTMLElement;
type Controls = {
  heading(group: number, title: string): HTMLButtonElement[];
  site(group: number, index: number): HTMLButtonElement;
};

export function siteGroups({ lists }: BookmarkBundle, mark: SiteMark, controls?: Controls) {
  return lists.map(({ title, items }, g) => {
    const label = title || "未命名分组";
    const heading = el("h2", {}, controls?.heading(g, label) ?? [el("span", { text: label })]);
    const counts = new Map<string, number>();
    for (const { name } of items) counts.set(name, (counts.get(name) ?? 0) + 1);
    const rows = items.map(({ name, url }, i) => {
      const entry = controls?.site(g, i) ?? el("a", { attrs: { href: url } });
      entry.classList.add("site");
      entry.title = url;
      const text = el("span", { className: "site-name", text: name });
      if (counts.get(name)! > 1) {
        const { host, pathname } = new URL(url);
        text.append(el("span", { className: "site-host", text: host + (pathname === "/" ? "" : pathname) }));
      }
      entry.append(mark(name, url, g === 0), text);
      return el("li", {}, [entry]);
    });
    return el("section", { className: g === 0 ? "group featured" : "group", attrs: { "data-group": String(g) } },
      [heading, el("ul", {}, rows)]);
  });
}
