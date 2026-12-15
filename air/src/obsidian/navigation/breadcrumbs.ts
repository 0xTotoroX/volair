// [INPUT] 当前聚焦目录、库名、最近列表状态和可用宽度。
// [OUTPUT] 保留真实目录对象的可点击路径，窄栏仅把放不下的层级收入菜单。
// [POS] 单栏顶栏的路径显示。跳转及历史记录由导航视图管理。
// [PROTOCOL] 路径不按文字重新寻址。隐藏层级可通过菜单访问，宽度恢复时重新显示。
import type { TFolder } from "obsidian";

export function ancestorsOf(folder: TFolder): TFolder[] {
  const chain: TFolder[] = [];
  for (let item: TFolder | null = folder; item; item = item.parent) chain.unshift(item);
  return chain;
}

export class Breadcrumbs {
  private readonly el: HTMLElement;
  private parents: HTMLButtonElement[] = [];
  private end?: HTMLElement;
  private overflow?: HTMLButtonElement;
  private folder?: TFolder;
  private recent = false;

  constructor(bar: HTMLElement, private jump: (folder: TFolder) => void, private menu: (event: MouseEvent) => void) {
    this.el = bar.createEl("nav", { cls: "air-n-path", attr: { "aria-label": "目录路径" } });
    this.el.oncontextmenu = menu;
  }

  matches(folder: TFolder, path: string, recent: boolean) {
    return this.folder === folder && this.el.title === path && recent === this.recent;
  }

  show(folder: TFolder, name: string, path: string, recent: boolean) {
    if (this.matches(folder, path, recent)) { this.fit(); return; }
    this.folder = folder;
    this.recent = recent;
    this.el.title = path;
    this.el.replaceChildren();
    this.parents = [];
    this.overflow = undefined;
    const chain = ancestorsOf(folder);
    if (!recent) chain.pop();
    const label = (item: TFolder) => item.isRoot() ? name : item.name;
    for (const item of chain) {
      const button = this.el.createEl("button", { cls: "air-n-crumb", type: "button" });
      button.textContent = label(item);
      button.setAttribute("aria-label", label(item));
      button.title = item.isRoot() ? name : item.path;
      button.onclick = () => this.jump(item);
      this.parents.push(button);
      if (this.parents.length === 1) {
        const more = this.overflow = this.el.createEl("button", { cls: "air-n-crumb air-n-trail-menu",
          type: "button", attr: { "aria-label": "选择上级目录", "aria-haspopup": "menu" } });
        more.textContent = "…";
        more.hidden = true;
        more.onclick = this.menu;
      }
    }
    this.end = this.el.createSpan("air-n-current");
    this.end.textContent = recent ? "最近打开" : label(folder);
    this.end.setAttribute("aria-current", "page");
    this.end.title = this.end.textContent;
    this.fit();
  }

  fit() {
    const { el, overflow, end, parents } = this;
    if (!overflow || !end || !el.clientWidth) return;
    overflow.hidden = true;
    for (const item of parents) item.hidden = false;
    const fits = () => el.scrollWidth <= el.clientWidth && end.scrollWidth <= end.clientWidth;
    if (fits()) return;
    // 先保留库名和离当前目录最近的几级，极窄时库名也可从同一个菜单进入。
    overflow.hidden = false;
    for (const item of parents.slice(1)) {
      item.hidden = true;
      if (fits()) return;
    }
    parents[0].hidden = true;
  }
}
