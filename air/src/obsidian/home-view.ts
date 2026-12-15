// [INPUT] 目录、笔记元数据及首页的排序与动效偏好。
// [OUTPUT] 可导航的房间和文件列表。
// [POS] 首页渲染与标签内状态。不负责注册全局入口。
// [PROTOCOL] 变更时检查首页、目录和工作区恢复。
import { ItemView, Notice, TFile, TFolder, setIcon, type TAbstractFile, type WorkspaceLeaf, type ViewStateResult } from "obsidian";
import { renderRooms } from "../obsidian-rooms";
import type { Home } from "./home";
import { mountAtlas } from "../atlas";
import { revealGraph } from "./orbit-view";

export const VIEW_TYPE = "air-library";
export const names = new Intl.Collator("zh-CN", { numeric: true });

function label(entry: TAbstractFile): string {
  if (entry instanceof TFile && entry.extension === "md") return entry.basename;
  if (entry.parent?.isRoot()) return entry.name.replace(/^[A-E] (?=收件箱$|主题库$|个人空间$|项目$|生活$|知识$|资料$)/, "");
  return entry.name;
}

export class AirView extends ItemView {
  private folder: TFolder | null = null;
  private stopMotion?: () => void;
  private atlas?: ReturnType<typeof mountAtlas>;
  private pendingHome = false;
  private previewPaths = new Set<string>();

  constructor(leaf: WorkspaceLeaf, private readonly home: Home) { super(leaf); }

  updateRoomOrder(): void {
    if (this.folder) return;
    if (this.home.orbit) { this.render(); return; }
    const map = this.contentEl.querySelector<HTMLElement>(".air-map");
    if (!map) return;
    const rooms = new Map(Array.from(map.children, el => [(el as HTMLElement).dataset.path!, el] as const));
    this.home.orderedFolders().forEach((folder, index) => {
      const room = rooms.get(folder.path);
      const slot = map.children[index] ?? null;
      if (room && room !== slot) map.insertBefore(room, slot);
    });
  }

  getViewType(): string { return VIEW_TYPE; }
  getDisplayText(): string { return "Air"; }
  getIcon(): string { return "library"; }

  prepareEntry(): void {
    this.atlas?.prepare();
  }

  showHome(replay = false): void {
    if (this.folder) this.enter(null);
    if (replay) this.atlas?.replay();
    else this.atlas?.overview();
  }

  getState(): Record<string, unknown> {
    return this.folder ? { folder: this.folder.path } : {};
  }

  async setState(state: Record<string, unknown>, result: ViewStateResult): Promise<void> {
    await super.setState(state, result);
    const target = typeof state.folder === "string" ? this.app.vault.getAbstractFileByPath(state.folder) : null;
    this.folder = target instanceof TFolder && !target.isRoot() ? target : null;
    this.render();
  }

  async onOpen(): Promise<void> {
    this.contentEl.addClass("air-library");
    this.register(() => this.stopMotion?.());
    this.register(() => this.atlas?.destroy());
    const resume = () => {
      if (this.pendingHome && !this.contentEl.ownerDocument.hidden && this.contentEl.clientWidth) this.render();
    };
    const watch = new ResizeObserver(resume);
    watch.observe(this.contentEl);
    this.register(() => watch.disconnect());
    this.registerDomEvent(this.contentEl.ownerDocument, "visibilitychange", resume);
    const vault = this.app.vault;
    let frame = 0;
    const redraw = () => {
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        this.render();
      });
    };
    this.register(() => cancelAnimationFrame(frame));
    this.registerEvent(this.app.metadataCache.on("changed", file => {
      if (this.previewPaths.has(file.path)) redraw();
    }));
    const refresh = (entry: TAbstractFile, oldPath?: string) => {
      const folder = this.folder ?? vault.getRoot();
      if (this.folder && vault.getAbstractFileByPath(this.folder.path) !== this.folder) {
        this.folder = null;
        redraw();
      } else if (folder.isRoot() && this.home.orbit) {
        // 星轨索引已合并处理目录变化，避免在同一批导入中反复构建。
        return;
      } else if (entry === folder || entry.parent === folder || (oldPath && oldPath.split("/").slice(0, -1).join("/") === (folder.isRoot() ? "" : folder.path))
        || (folder.isRoot() && (entry.parent?.parent === folder || oldPath?.split("/").length === 2))) {
        redraw();
      }
    };
    this.registerEvent(vault.on("create", entry => refresh(entry)));
    this.registerEvent(vault.on("delete", entry => refresh(entry, entry.path)));
    this.registerEvent(vault.on("rename", refresh));
    this.app.workspace.onLayoutReady(() => this.render());
    this.render();
  }

  private enter(folder: TFolder | null): void {
    this.folder = folder;
    this.render();
    this.contentEl.scrollTop = 0;
    this.contentEl.querySelector<HTMLElement>("h1, .air-room-open, .air-orbit-door")?.focus({ preventScroll: true });
    this.app.workspace.requestSaveLayout();
  }

  refreshHome(): void {
    if (this.folder) return;
    if (this.home.orbit && (!this.contentEl.clientWidth || this.contentEl.ownerDocument.hidden)) {
      this.pendingHome = true;
      return;
    }
    this.render();
  }

  private render(): void {
    this.pendingHome = false;
    if (!this.folder && this.home.orbit && this.atlas) {
      this.atlas.refresh();
      return;
    }
    this.atlas?.destroy();
    this.atlas = undefined;
    this.stopMotion?.();
    this.stopMotion = undefined;
    const root = this.contentEl;
    this.previewPaths.clear();
    root.empty();
    const vault = this.app.vault;
    const current = this.folder ?? vault.getRoot();
    const main = root.createEl("main", { cls: "air-library-page" });
    if (!this.folder && this.home.orbit) {
      this.atlas = mountAtlas(main, this.app, {
        folders: () => this.home.orderedFolders(), label,
        hidden: (path, folder) => this.home.orbit?.excluded(path, folder) ?? true,
        private: path => this.home.orbit?.isPrivate(path) ?? true,
        graph: () => revealGraph(this.app).catch(() => { new Notice("无法打开关系图谱。"); }),
        motion: () => this.home.motion, swap: (a, b) => this.home.swapRooms(a, b),
      });
      return;
    }
    if (this.folder) {
      const trail = main.createEl("nav", { cls: "air-trail", attr: { "aria-label": "上级目录" } });
      const ancestors: TFolder[] = [];
      for (let parent = this.folder.parent; parent; parent = parent.parent) ancestors.unshift(parent);
      for (const parent of ancestors) {
        const back = trail.createEl("button", { text: parent.isRoot() ? "笔记库" : label(parent) });
        back.onclick = () => this.enter(parent.isRoot() ? null : parent);
      }
    }
    if (this.folder) main.createEl("h1", { text: label(current), attr: { tabindex: "-1" } });
    else main.setAttribute("aria-label", "笔记库");
    const entries = current.isRoot() ? this.home.orderedFolders() : current.children
      .filter(entry => !this.home.orbit?.excluded(entry.path, entry instanceof TFolder))
      .sort((a, b) => Number(b instanceof TFolder) - Number(a instanceof TFolder)
      || Number(a.name.startsWith("_")) - Number(b.name.startsWith("_")) || names.compare(a.name, b.name));
    if (!entries.length) {
      main.createEl("p", { cls: "air-empty", text: current.isRoot() ? "笔记库中还没有文件夹。" : "这个文件夹是空的。" });
      return;
    }
    const open = (entry: TAbstractFile, newTab: boolean) => {
      if (entry instanceof TFolder) this.enter(entry);
      else if (entry instanceof TFile) {
        const leaf = newTab ? this.app.workspace.getLeaf("tab") : this.leaf;
        void leaf.openFile(entry).catch(() => new Notice("无法打开文件：" + entry.name));
      }
    };
    if (current.isRoot()) {
      this.stopMotion = renderRooms(main, entries.filter((entry): entry is TFolder => entry instanceof TFolder),
        this.app.metadataCache, label, open, (a, b) => this.home.swapRooms(a, b), this.home.motion);
      for (const button of main.querySelectorAll<HTMLElement>(".air-exhibit[data-path]")) {
        this.previewPaths.add(button.dataset.path!);
      }
      return;
    }
    const list = main.createEl("ul", { cls: "air-entries" });
    for (const entry of entries) {
      const button = list.createEl("li").createEl("button", { attr: { "data-path": entry.path } });
      const isFolder = entry instanceof TFolder;
      button.draggable = isFolder || (entry instanceof TFile && entry.extension === "md");
      setIcon(button.createSpan({ cls: "air-entry-icon" }), isFolder ? "folder" : "file");
      button.createSpan({ text: label(entry) });
      button.onclick = event => open(entry, event.metaKey || event.ctrlKey);
    }
  }
}
