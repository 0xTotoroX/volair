// [INPUT] 本库选择的命令和 Obsidian 已注册的操作。
// [OUTPUT] 侧栏、笔记标题栏、文件菜单及编辑器菜单的快捷入口。
// [POS] 通过宿主执行命令，原图床快捷入口仅在 Air 同类菜单未运行时显示。
// [PROTOCOL] 保留旧标签和命令 ID，任何命令都只能由用户触发。
import { FuzzySuggestModal, MarkdownView, Modal, Notice, Setting, TFile,
  type App, type Command, type Menu, type Plugin } from "obsidian";
import { provideActions } from "./file-actions";
import type { AirConfig } from "./config";
import { FeatureScope, type Feature } from "./features";

const locations = { ribbon: "侧栏", header: "笔记标题栏", file: "文件菜单", editor: "编辑器菜单" };
type Location = keyof typeof locations;
type Shortcut = { at: Location; id: string; name: string; icon: string };
type Commands = { commands: Record<string, Command>; executeCommandById(id: string): boolean };
function manager(app: App) { return (app as App & { commands: Commands }).commands; }
const formatCommands = new Set(["obsidian-linter:lint-file", "air-library:format-note"]);

export function shortcutList(input: unknown): Shortcut[] {
  if (!Array.isArray(input)) return [];
  return input.filter((v): v is Shortcut => v && Object.hasOwn(locations, v.at) &&
    [v.id, v.name, v.icon].every(s => typeof s === "string" && s.length > 0));
}

class Picker extends FuzzySuggestModal<Command> {
  constructor(app: App, private entries: Shortcut[], private at: Location, private select: (c: Command) => void) {
    super(app);
    this.setPlaceholder("添加到" + locations[at]);
  }
  getItems() {
    return Object.values(manager(this.app).commands).filter(c =>
      !this.entries.some(s => s.at === this.at && s.id === c.id));
  }
  getItemText(c: Command) { return c.name; }
  onChooseItem(c: Command) { this.select(c); }
}

class ShortcutSettings extends Modal {
  constructor(app: App, private read: () => Shortcut[], private save: (items: Shortcut[]) => Promise<void>) {
    super(app);
  }
  onOpen() {
    this.contentEl.addClass("air-modal");
    this.setTitle("快捷操作");
    const root = this.contentEl;
    root.empty();
    const refresh = async (items: Shortcut[]) => {
      await this.save(items);
      this.onOpen();
    };
    for (const at of Object.keys(locations) as Location[]) {
      const heading = new Setting(root).setHeading().setName(locations[at]);
      if (at === "ribbon") heading.addExtraButton(button =>
        button.setIcon("minus").setTooltip("添加分隔线").onClick(() => {
          const list = this.read();
          let index = 1;
          while (list.some(item => item.id === "divider-" + index)) index++;
          const name = index === 1 ? "分隔线" : "分隔线 " + index;
          return refresh([...list, { at, name, id: "divider-" + index, icon: "minus" }]);
        }));
      heading.addExtraButton(add =>
        add.setIcon("plus").setTooltip("添加命令").onClick(() => choose(this.app, this.read, at, refresh)));
      const entries = this.read();
      for (const entry of entries.filter(s => s.at === at)) {
        const row = new Setting(root).setName(entry.name);
        if (!isDivider(entry) && !manager(this.app).commands[entry.id]) row.setDesc("对应命令暂不可用");
        row.addExtraButton(remove => remove.setIcon("x").setTooltip("移除快捷入口")
          .onClick(() => refresh(this.read().filter(s => s.at !== at || s.id !== entry.id))));
      }
    }
  }
}

function choose(app: App, read: () => Shortcut[], at: Location, save: (items: Shortcut[]) => Promise<void>) {
  new Picker(app, read(), at, c => {
    const entries = read();
    if (entries.some(s => s.at === at && (s.id === c.id || s.name === c.name))) return;
    void save([...entries, { at, id: c.id, name: c.name, icon: c.icon || "command" }]);
  }).open();
}

function isDivider(item: Shortcut) { return item.at === "ribbon" && item.id.startsWith("divider-"); }

// 原菜单仍留在配置里。新功能自带文件菜单，随实际命令的注册状态切换。
export function replacedImageMenu(id: string, commands: Commands["commands"]): boolean {
  const replacement = id === "obsidian-image-auto-upload-plugin:Upload all images" ? "image-upload"
    : id === "obsidian-image-auto-upload-plugin:Download all images" ? "image-download" : null;
  return replacement !== null && Object.hasOwn(commands, "air-library:" + replacement);
}

export async function runShortcut(app: App, id: string, file?: TFile): Promise<boolean> {
  const commands = manager(app);
  if (!Object.hasOwn(commands.commands, id)) return false;
  // 图床命令使用当前文件。右键非活动笔记时，先确认已切换到目标。
  if (file && id.startsWith("obsidian-image-auto-upload-plugin:")) {
    if (file.extension !== "md") return false;
    const ws = app.workspace;
    if (ws.getActiveViewOfType(MarkdownView)?.file !== file) {
      const existing = ws.getLeavesOfType("markdown").find(l => (l.view as MarkdownView).file === file);
      if (existing) {
        await ws.revealLeaf(existing);
        ws.setActiveLeaf(existing, { focus: true });
      }
      else await ws.getLeaf("tab").openFile(file, { active: true });
    }
    if (ws.getActiveViewOfType(MarkdownView)?.file !== file || ws.getActiveFile() !== file) return false;
  }
  return commands.executeCommandById(id);
}

function bind(scope: FeatureScope, items: Shortcut[], add: (at: Location) => void) {
  const { app } = scope;
  const ws = app.workspace;
  const run = (s: Shortcut, file?: TFile) => {
    if (!scope.active) return;
    void runShortcut(app, s.id, file).catch(() => false).then(ok => {
      if (!ok) new Notice("此处无法执行「" + s.name + "」。");
    });
  };
  for (const entry of items.filter(s => s.at === "ribbon")) {
    const divider = isDivider(entry);
    const button = scope.addRibbonIcon(entry.icon, entry.name, () => { if (!divider) run(entry); });
    if (divider) {
      button.addClass("air-ribbon-divider");
      button.setAttribute("role", "separator");
      button.tabIndex = -1;
    }
  }

  provideActions(scope, file => [
    ...items.filter(s => s.at === "file" && !!manager(app).commands[s.id] &&
      !replacedImageMenu(s.id, manager(app).commands) &&
      !/(?:^|:|-)(?:rename|delete|trash|move|duplicate|new)(?:-|$)/i.test(s.id) &&
      !/^(重命名|删除|移入回收站|移动到)/.test(s.name) &&
      !s.id.startsWith("air-library:image-") &&
      (!s.id.startsWith("obsidian-image-auto-upload-plugin:") || file.extension === "md"))
      .map(s => ({...s, run: () => run(s, file)})),
    {id:"air-library:choose-file-action", name:"添加命令", icon:"plus-circle", run:()=>add("file")},
  ]);

  const menu = (at: "file" | "editor", menu: Menu, file?: TFile) => {
    for (const s of items) {
      // 部分主题隐藏页面标题栏，编辑器右键仍能格式化当前笔记。
      const fallback = at === "editor" && s.at === "header" && formatCommands.has(s.id) &&
        !items.some(entry => entry.at === at && entry.id === s.id);
      if (!(s.at === at || fallback) || !manager(app).commands[s.id]) continue;
      if (at === "file" && replacedImageMenu(s.id, manager(app).commands)) continue;
      if (s.id.startsWith("obsidian-image-auto-upload-plugin:") && file?.extension !== "md") continue;
      menu.addItem(m => m.setTitle(s.name).setIcon(s.icon).onClick(() => run(s, file)));
    }
    menu.addItem(m => m.setTitle("添加命令").setIcon("plus-circle").onClick(() => add(at)));
  };
  scope.registerEvent(ws.on("file-menu", (m, f) => menu("file", m, f instanceof TFile ? f : undefined)));
  scope.registerEvent(ws.on("editor-menu", m => menu("editor", m)));

  const headers = () => {
    for (const leaf of ws.getLeavesOfType("markdown")) {
      const view = leaf.view;
      if (!(view instanceof MarkdownView) || view.containerEl.querySelector(".air-header-action")) continue;
      for (const s of items.filter(s => s.at === "header")) {
        if (manager(app).commands[s.id]) {
          view.addAction(s.icon, s.name, () => {
            if (ws.activeLeaf !== leaf) ws.setActiveLeaf(leaf, { focus: true });
            run(s);
          }).addClass("air-header-action");
        }
      }
      view.addAction("plus", "添加新命令", () => add("header")).addClass("air-header-action");
    }
  };
  ws.onLayoutReady(() => { if (scope.active) headers(); });
  scope.registerEvent(ws.on("layout-change", headers));
  scope.registerEvent(ws.on("active-leaf-change", headers));
  const clearHeaders = () => {
    for (const leaf of ws.getLeavesOfType("markdown")) {
      leaf.view.containerEl?.querySelectorAll(".air-header-action").forEach(el => el.remove());
    }
  };
  scope.register(clearHeaders);
  return () => {
    if (scope.active && ws.layoutReady) { clearHeaders(); headers(); }
  };
}

export function shortcuts(host: Plugin, config: AirConfig): Feature & { refreshHeaders(): void } {
  let active: FeatureScope | undefined;
  let bindings: FeatureScope | undefined;
  let update: (() => void) | undefined;
  const read = () => shortcutList(config.option("shortcuts"));
  const refresh = () => {
    if (!active?.active) return;
    if (bindings) active.removeChild(bindings);
    bindings = active.addChild(new FeatureScope(host));
    update = bind(bindings, read(), at => choose(host.app, read, at, save));
  };
  const save = async (items: Shortcut[]) => {
    try {
      await config.saveOption("shortcuts", items);
      refresh();
    } catch (error) {
      console.warn("Air 快捷操作更新失败", error);
      new Notice("快捷操作更新失败，请重试。");
    }
  };
  return {
    id: "quickAccess", group: "笔记工具", label: "快捷操作", icon: "command",
    refreshHeaders: () => update?.(),
    description: "自定义侧栏、笔记标题栏和右键菜单。",
    configure: () => new ShortcutSettings(host.app, read, save).open(),
    start(scope) {
      active = scope;
      scope.register(() => { active = bindings = undefined; update = undefined; });
      refresh();
    },
  };
}
