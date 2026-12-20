// [INPUT] Obsidian 索引、访问顺序、本机排除列表及按库保存的个人空间选项。
// [OUTPUT] 按需更新的关系数据，图谱、轨道和浮签共用可见性判断。
// [POS] 每个库共享一份快照，访问轨迹不写入配置或笔记。
// [PROTOCOL] 路径、索引和最近记录发生变化时失效。隐藏路径只保存在本机。
import { Modal, Notice, Setting, TFile, TFolder, type App, type TAbstractFile } from "obsidian";
import { buildOrbit, hiddenPath, isWithin, normalizePaths, personalRoot, privatePath, type OrbitData } from "./orbit-data";
import type { FeatureScope } from "./features";

const localKey = "air-library:orbit-exclusions";
const ordinaryKey = "air-library:ordinary-personal-roots";

export function ordinaryRoots(app: App): string[] {
  const saved: unknown = app.loadLocalStorage(ordinaryKey);
  return Array.isArray(saved) ? saved.filter((v): v is string => typeof v === "string" && personalRoot(v)) : [];
}

export function exclusions(app: App): string[] {
  const value = app.loadLocalStorage(localKey);
  return typeof value === "string" ? normalizePaths(value) : [];
}

export class OrbitPrivacy extends Modal {
  constructor(app: App, private changed: () => void) { super(app); }
  onOpen() {
    this.contentEl.addClass("air-modal");
    this.setTitle("星轨首页");
    const original = ordinaryRoots(this.app);
    const ordinary = new Set(original);
    const roots = this.app.vault.getRoot().children.filter(f => f instanceof TFolder && personalRoot(f.path));
    const targets = new Map(roots.map(f => [f.path, f]));
    for (const folder of roots) {
      const path = folder.path;
      new Setting(this.contentEl).setName("将「" + path + "」作为普通目录")
        .setDesc("允许默认展开、全库搜索、最近和预览。图片可手动选取上传。独立私密子目录仍受保护。")
        .addToggle(toggle => toggle.setValue(ordinary.has(path)).onChange(on => {
          if (on) ordinary.add(path);
          else ordinary.delete(path);
        }));
    }
    new Setting(this.contentEl).setName("额外隐藏的路径")
      .setDesc("每行填写一个库内路径。隐藏优先，以上设置只保存在本机当前库。");
    const input = this.contentEl.createEl("textarea", {
      cls: "air-code-extensions", attr: { rows: "5", "aria-label": "额外隐藏的路径", spellcheck: "false" },
    });
    input.value = exclusions(this.app).join("\n");
    new Setting(this.contentEl).addButton(b => b.setButtonText("保存").setCta().onClick(() => {
      const paths = normalizePaths(input.value);
      if (paths.some(p => p.split("/").some(s => !s || s === "." || s === ".."))) {
        new Notice("请填写从笔记库根目录开始的路径。"); return;
      }
      const changedRoots = [...targets.keys()].filter(path => ordinary.has(path) !== original.includes(path));
      if (changedRoots.some(path => this.app.vault.getAbstractFileByPath(path) !== targets.get(path))) {
        new Notice("目录已变化，请重新打开设置。"); return;
      }
      try {
        this.app.saveLocalStorage(localKey, paths.join("\n"));
        if (changedRoots.length) this.app.saveLocalStorage(ordinaryKey, [...ordinary]);
      } catch {
        new Notice("本机设置未能完整保存，请重新核对。");
      }
      const saved = ordinaryRoots(this.app);
      const detail = changedRoots.filter(path => saved.includes(path) !== original.includes(path));
      this.changed();
      window.dispatchEvent(new CustomEvent("air-library-privacy-change", { detail }));
      this.close();
    }));
  }
}

export class OrbitIndex {
  private snapshot?: OrbitData;
  private recent: TFile[] = [];
  private hidden: string[];
  private ordinary: string[];
  private readonly app: App;
  private readonly redraw: () => void;
  constructor(scope: FeatureScope, update: () => void, directoryOnly = false) {
    const app = this.app = scope.app;
    this.hidden = exclusions(app);
    this.ordinary = ordinaryRoots(app);
    let timer: number | undefined;
    this.redraw = () => {
      this.snapshot = undefined;
      window.clearTimeout(timer);
      timer = window.setTimeout(() => { if (scope.active) update(); }, 110);
    };
    scope.register(() => window.clearTimeout(timer));
    const remember = (file: TFile | null) => {
      if (!file || file.extension !== "md" || !this.allowed(file.path) || this.recent[0] === file) return;
      this.recent = [file, ...this.recent.filter(other => other !== file)].slice(0, 10);
      this.redraw();
    };
    if (!directoryOnly) {
      remember(app.workspace.getActiveFile());
      scope.registerEvent(app.workspace.on("file-open", remember));
      scope.registerEvent(app.metadataCache.on("resolved", this.redraw));
    }
    // 外观设置以外的本库排除规则发生变化时，旧快照也必须失效。
    const settings = app.vault as App["vault"] & {
      on(event: "config-changed", cb: (key: string) => void): import("obsidian").EventRef;
    };
    scope.registerEvent(settings.on("config-changed", key => {
      if (key === "userIgnoreFilters") this.redraw();
    }));
    if (!directoryOnly) scope.registerEvent(app.vault.on("modify", file => {
      if (file instanceof TFile && file.extension === "md") this.redraw();
    }));
    for (const event of ["rename", "delete", "create"] as const) {
      const changed = (file: TAbstractFile) => {
        if (event === "delete") this.recent = this.recent.filter(other => !isWithin(other.path, file.path));
        this.redraw();
      };
      const v = app.vault;
      scope.registerEvent(event === "rename" ? v.on("rename", changed)
        : event === "delete" ? v.on("delete", changed) : v.on("create", changed));
    }
  }

  reloadPrivacy() {
    this.hidden = exclusions(this.app);
    this.ordinary = ordinaryRoots(this.app);
    this.recent = this.recent.filter(f => this.allowed(f.path));
    this.snapshot = undefined;
  }

  // 同时兼容按目录结尾斜杠配置的 Obsidian 排除规则。
  excluded(path: string, folder = false) {
    const cache = this.app.metadataCache as App["metadataCache"] & { isUserIgnored?(path: string): boolean };
    return hiddenPath(path, this.hidden) ||
      !!cache.isUserIgnored?.(path) || (folder && !!cache.isUserIgnored?.(path + "/"));
  }

  isPrivate(path: string) {
    return privatePath(path, [], this.ordinary);
  }

  allowed(path: string, folder = false) {
    return !this.isPrivate(path) && !this.excluded(path, folder);
  }

  visible(entry: TAbstractFile) {
    return this.allowed(entry.path, entry instanceof TFolder);
  }

  resolve(path: string) {
    if (!this.allowed(path)) return null;
    return this.app.vault.getFileByPath(path);
  }

  get data(): OrbitData {
    if (!this.snapshot) {
      const { vault, metadataCache, workspace } = this.app;
      const history = this.recent.map(f => f.path).concat(workspace.getLastOpenFiles());
      const files = vault.getMarkdownFiles().map(f => ({ path: f.path, mtime: f.stat.mtime }));
      this.snapshot = buildOrbit(files, metadataCache.resolvedLinks, history, path => this.allowed(path));
    }
    return this.snapshot;
  }
}
