import { ItemView, Notice, Plugin, TFile, TFolder, setIcon, type TAbstractFile, type WorkspaceLeaf, type ViewStateResult } from "obsidian";
import { registerNativeDrag } from "./obsidian-native-drag";
import { applySavedOrder } from "./utils";
import { renderRooms } from "./obsidian-rooms";

const VIEW_TYPE = "air-library";
const names = new Intl.Collator("zh-CN", { numeric: true });

function label(entry: TAbstractFile): string {
  if (entry instanceof TFile && entry.extension === "md") return entry.basename;
  if (entry.parent?.isRoot()) return entry.name.replace(/^[A-E] (?=收件箱$|项目$|生活$|知识$|资料$)/, "");
  return entry.name;
}

class AirView extends ItemView {
  private folder: TFolder | null = null;
  private previewPaths = new Set<string>();

  constructor(leaf: WorkspaceLeaf, private readonly plugin: AirPlugin) { super(leaf); }

  updateRoomOrder(): void {
    if (this.folder) return;
    const map = this.contentEl.querySelector<HTMLElement>(".air-map");
    if (!map) return;
    const rooms = new Map(Array.from(map.children, el => [(el as HTMLElement).dataset.path!, el] as const));
    this.plugin.orderedFolders().forEach((folder, index) => {
      const room = rooms.get(folder.path);
      const slot = map.children[index] ?? null;
      if (room && room !== slot) map.insertBefore(room, slot);
    });
  }

  getViewType(): string { return VIEW_TYPE; }
  getDisplayText(): string { return "Air"; }
  getIcon(): string { return "library"; }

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
    this.contentEl.querySelector<HTMLElement>("h1, .air-room-open")?.focus({ preventScroll: true });
    this.app.workspace.requestSaveLayout();
  }

  private render(): void {
    const root = this.contentEl;
    this.previewPaths.clear();
    root.empty();
    const vault = this.app.vault;
    const current = this.folder ?? vault.getRoot();
    const main = root.createEl("main", { cls: "air-library-page" });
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
    const entries = current.isRoot() ? this.plugin.orderedFolders() : [...current.children].sort((a, b) => Number(b instanceof TFolder) - Number(a instanceof TFolder)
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
      renderRooms(main, entries.filter((entry): entry is TFolder => entry instanceof TFolder), this.app.metadataCache, label, open, (a, b) => this.plugin.swapRooms(a, b));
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

export default class AirPlugin extends Plugin {
  private roomOrder: string[] = [];
  private writes: Promise<void> = Promise.resolve();
  private opening: Promise<void> = Promise.resolve();

  private defaultFolders(): TFolder[] {
    return this.app.vault.getRoot().children.filter((entry): entry is TFolder => entry instanceof TFolder)
      .sort((a, b) => Number(a.name.startsWith("_")) - Number(b.name.startsWith("_")) || names.compare(a.name, b.name));
  }

  orderedFolders(): TFolder[] {
    const folders = this.defaultFolders();
    const byPath = new Map(folders.map(folder => [folder.path, folder]));
    return applySavedOrder([...byPath.keys()], this.roomOrder).map(path => byPath.get(path)!);
  }

  private changeOrder(edit: (saved: string[]) => string[] | null): Promise<void> {
    // Read-modify-write serially, including swaps from another Air pane.
    this.writes = this.writes.then(async () => {
      const data = (await this.loadData()) ?? {};
      const saved = Array.isArray(data.roomOrder) ? data.roomOrder.filter((p: unknown) => typeof p === "string") : [];
      const order = edit(saved);
      if (!order) return;
      if (order.length) data.roomOrder = order;
      else delete data.roomOrder;
      await this.saveData(data);
      this.roomOrder = order;
      for (const leaf of this.app.workspace.getLeavesOfType(VIEW_TYPE)) {
        if (leaf.view instanceof AirView) leaf.view.updateRoomOrder();
      }
    }).catch(error => {
      console.warn("Air 房间顺序保存失败", error);
      new Notice("房间顺序未保存，请再试一次。");
    });
    return this.writes;
  }

  swapRooms(from: string, to: string): Promise<void> {
    return this.changeOrder(saved => {
      const defaults = this.defaultFolders().map(folder => folder.path);
      const paths = applySavedOrder(defaults, saved);
      const a = paths.indexOf(from), b = paths.indexOf(to);
      if (a < 0 || b < 0 || a === b) return null;
      [paths[a], paths[b]] = [paths[b], paths[a]];
      return paths.every((path, i) => path === defaults[i]) ? [] : paths;
    });
  }

  async onload(): Promise<void> {
    const data = await this.loadData();
    if (Array.isArray(data?.roomOrder)) this.roomOrder = data.roomOrder.filter((p: unknown) => typeof p === "string");
    this.registerView(VIEW_TYPE, leaf => new AirView(leaf, this));
    this.registerEvent(this.app.vault.on("rename", (entry, oldPath) => {
      if (!(entry instanceof TFolder) || oldPath.includes("/")) return;
      const newPath = entry.parent?.isRoot() ? entry.path : null;
      void this.changeOrder(saved => {
        if (!saved.includes(oldPath)) return null;
        return newPath ? saved.map(p => p === oldPath ? newPath : p) : saved.filter(p => p !== oldPath);
      });
    }));
    this.registerEvent(this.app.vault.on("delete", entry => {
      if (entry instanceof TFolder && !entry.path.includes("/")) {
        void this.changeOrder(saved => saved.includes(entry.path) ? saved.filter(p => p !== entry.path) : null);
      }
    }));

    this.addRibbonIcon("library", "打开 Air", () => {
      void this.activateView();
    });

    this.addCommand({
      id: "open-library",
      name: "打开 Air",
      callback: () => {
        void this.activateView();
      },
    });

    this.watchNewTabs();
    void registerNativeDrag(this).catch((error) => console.warn("无法启用原生拖放", error));
  }

  private watchNewTabs(): void {
    const { workspace } = this.app;
    const seen = new WeakSet<WorkspaceLeaf>();
    const pending = new Set<WorkspaceLeaf>();
    let active: WorkspaceLeaf | null = null;
    let frame = 0;
    let stopped = false;
    this.register(() => {
      stopped = true;
      cancelAnimationFrame(frame);
    });
    workspace.onLayoutReady(() => {
      if (stopped) return;
      workspace.iterateAllLeaves(leaf => { seen.add(leaf); });
      this.registerEvent(workspace.on("active-leaf-change", leaf => {
        active = leaf;
        if (!leaf || seen.has(leaf)) return;
        if (!this.isEmptyTab(leaf)) {
          seen.add(leaf);
          return;
        }
        // Obsidian can coalesce several activations into one notification.
        for (const blank of workspace.getLeavesOfType("empty")) {
          if (seen.has(blank) || blank.getRoot() !== leaf.getRoot()) continue;
          seen.add(blank);
          pending.add(blank);
        }
        if (frame) return;
        // A leaf reserved for a file can start empty. Recheck once its caller
        // has had a chance to set the view state.
        frame = requestAnimationFrame(() => {
          frame = 0;
          const empty = active;
          const batch = [...pending];
          pending.clear();
          if (!empty || !batch.includes(empty) || !this.isEmptyTab(empty)) return;
          void this.activateView(empty, batch);
        });
      }));
    });
  }

  private isEmptyTab(leaf: WorkspaceLeaf): boolean {
    const { workspace } = this.app;
    if (!workspace.getLeavesOfType("empty").includes(leaf)) return false;
    const root = leaf.getRoot();
    return root !== workspace.leftSplit && root !== workspace.rightSplit;
  }

  activateView(empty?: WorkspaceLeaf, batch: WorkspaceLeaf[] = []): Promise<void> {
    const { workspace } = this.app;
    this.opening = this.opening.then(async () => {
      if (empty && !this.isEmptyTab(empty)) return;
      const existing = workspace.getLeavesOfType(VIEW_TYPE);
      const recent = workspace.getMostRecentLeaf();
      const keeper = existing.find(leaf => leaf === recent) ?? existing[0];
      const leaf = keeper ?? empty ?? (recent && this.isEmptyTab(recent) ? recent : workspace.getLeaf("tab"));
      if (!keeper) await leaf.setViewState({ type: VIEW_TYPE, active: true });
      await workspace.revealLeaf(leaf);
      workspace.setActiveLeaf(leaf, { focus: true });
      for (const blank of batch) {
        if (blank !== leaf && this.isEmptyTab(blank)) blank.detach();
      }
    }).catch(error => {
      console.warn("无法打开 Air", error);
      new Notice("无法打开 Air，请重试。");
    });
    return this.opening;
  }
}
