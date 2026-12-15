// [INPUT] 笔记库事件、Air 配置、标签页。
// [OUTPUT] 首页导航、房间排序和空白标签接管。
// [POS] 首页业务层，视图和偏好分开管理。
// [PROTOCOL] 变更时检查启动、已有标签和拖动排序。
import { Notice, TFolder, type Plugin, type WorkspaceLeaf } from "obsidian";
import { applySavedOrder } from "../utils";
import { AirView, names, VIEW_TYPE } from "./home-view";
import type { AirConfig } from "./config";
import type { Feature, FeatureScope } from "./features";
import { OrbitIndex, OrbitPrivacy } from "./orbit-index";

export class Home {
  private opening: Promise<void> = Promise.resolve();
  private disposed = false;
  motion = false;
  orbit?: OrbitIndex;

  constructor(private readonly host: Plugin, private readonly config: AirConfig) {
    host.register(() => { this.disposed = true; });
    host.registerView(VIEW_TYPE, leaf => new AirView(leaf, this));
    host.registerEvent(this.app.vault.on("rename", (entry, oldPath) => {
      if (!(entry instanceof TFolder) || oldPath.includes("/")) return;
      const newPath = entry.parent?.isRoot() ? entry.path : null;
      void this.changeOrder(saved => {
        if (!saved.includes(oldPath)) return null;
        return newPath ? saved.map(p => p === oldPath ? newPath : p) : saved.filter(p => p !== oldPath);
      });
    }));
    host.registerEvent(this.app.vault.on("delete", entry => {
      if (entry instanceof TFolder && !entry.path.includes("/")) {
        void this.changeOrder(saved => saved.includes(entry.path) ? saved.filter(p => p !== entry.path) : null);
      }
    }));
  }

  private get app() { return this.host.app; }

  features(): Feature[] {
    return [
      {
        id: "homeEntry", group: "首页", label: "侧栏和命令面板入口", icon: "library", defaultOn: true,
        start: scope => scope.action("open-library", "打开 Air", () => this.activateView(), "library"),
      },
      {
        id: "homeOnStartup", group: "首页", label: "启动时打开首页", icon: "house",
        description: "保留上次打开的笔记标签。",
        start: (scope, startup) => {
          if (startup) this.app.workspace.onLayoutReady(() => {
            if (scope.active) void this.activateView(undefined, [], scope);
          });
        },
      },
      {
        id: "homeOnNewTab", group: "首页", label: "新标签页显示首页", icon: "square-plus", defaultOn: true,
        start: scope => this.watchNewTabs(scope),
      },
      {
        id: "orbitHome", group: "首页", label: "星轨首页", icon: "orbit",
        description: "按目录浏览或搜索笔记。浅色显示地球，深色显示月球。关闭后切回房间。",
        configure: () => new OrbitPrivacy(this.app, () => {
          this.orbit?.reloadPrivacy();
          this.refreshHome();
        }).open(),
        start: scope => {
          scope.registerHoverLinkSource("air-orbit", { display: "Air 星轨", defaultMod: true });
          this.orbit = new OrbitIndex(scope, () => this.refreshHome(), true);
          scope.register(() => { this.orbit = undefined; this.refreshHome(); });
          this.refreshHome();
        },
      },
      {
        id: "roomMotion", group: "首页", label: "首页动效", icon: "orbit", defaultOn: true,
        description: "控制星球自转、轨道流光、展开动画和房间指针动效。遵循系统减弱动态效果设置。",
        start: scope => {
          this.setMotion(true);
          scope.register(() => this.setMotion(false));
        },
      },
    ];
  }

  setMotion(on: boolean): void {
    if (this.disposed || this.motion === on) return;
    this.motion = on;
    this.refreshHome();
  }

  private refreshHome() {
    if (this.disposed) return;
    for (const leaf of this.app.workspace.getLeavesOfType(VIEW_TYPE)) {
      if (leaf.view instanceof AirView) leaf.view.refreshHome();
    }
  }

  private defaultFolders(): TFolder[] {
    return this.app.vault.getRoot().children.filter((entry): entry is TFolder => entry instanceof TFolder)
      .sort((a, b) => Number(a.name.startsWith("_")) - Number(b.name.startsWith("_")) || names.compare(a.name, b.name));
  }

  orderedFolders(): TFolder[] {
    const folders = this.defaultFolders();
    const byPath = new Map(folders.map(folder => [folder.path, folder]));
    return applySavedOrder([...byPath.keys()], this.config.order).map(path => byPath.get(path)!);
  }

  private changeOrder(edit: (saved: string[]) => string[] | null): Promise<void> {
    return this.config.saveOrder(edit).then(() => {
      for (const leaf of this.app.workspace.getLeavesOfType(VIEW_TYPE)) {
        if (leaf.view instanceof AirView) leaf.view.updateRoomOrder();
      }
    }).catch(error => {
      console.warn("Air 房间顺序保存失败", error);
      new Notice("房间顺序未保存，请再试一次。");
    });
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

  watchNewTabs(scope: FeatureScope): void {
    const { workspace } = this.app;
    const seen = new WeakSet<WorkspaceLeaf>();
    const pending = new Set<WorkspaceLeaf>();
    let active: WorkspaceLeaf | null = null;
    let frame = 0;
    let stopped = false;
    scope.register(() => {
      stopped = true;
      if (frame) cancelAnimationFrame(frame);
    });
    workspace.onLayoutReady(() => {
      if (stopped) return;
      workspace.iterateAllLeaves(leaf => { seen.add(leaf); });
      scope.registerEvent(workspace.on("active-leaf-change", leaf => {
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
          void this.activateView(empty, batch, scope);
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

  activateView(empty?: WorkspaceLeaf, batch: WorkspaceLeaf[] = [], scope?: FeatureScope): Promise<void> {
    const { workspace } = this.app;
    this.opening = this.opening.then(async () => {
      if (this.disposed || (scope && !scope.active) || (empty && !this.isEmptyTab(empty))) return;
      const existing = workspace.getLeavesOfType(VIEW_TYPE);
      const recent = workspace.getMostRecentLeaf();
      const keeper = existing.find(leaf => leaf === recent) ?? existing[0];
      const leaf = keeper ?? empty ?? (recent && this.isEmptyTab(recent) ? recent : workspace.getLeaf("tab"));
      if (!keeper) await leaf.setViewState({ type: VIEW_TYPE, active: true });
      if (this.disposed) return;
      const replay = !!empty || !!scope;
      if (replay && leaf.view instanceof AirView) leaf.view.prepareEntry();
      await workspace.revealLeaf(leaf);
      workspace.setActiveLeaf(leaf, { focus: true });
      for (const blank of batch) {
        if (blank !== leaf && this.isEmptyTab(blank)) blank.detach();
      }
      if (!this.disposed && leaf.view instanceof AirView) leaf.view.showHome(replay);
    }).catch(error => {
      console.warn("无法打开 Air", error);
      new Notice("无法打开 Air，请重试。");
    });
    return this.opening;
  }
}
