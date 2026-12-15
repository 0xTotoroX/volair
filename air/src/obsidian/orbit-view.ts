// [INPUT] 当前库目录、已过滤快照、导航及排序操作。
// [OUTPUT] 四周的真实目录、可聚焦节点、三轨列表与原生图谱入口。
// [POS] 只负责首页交互，位置和绘制由 orbit-data、orbit-canvas 提供。
// [PROTOCOL] 节点、悬停及打开文件都须检查有效路径，不在首页渲染笔记正文。
import { Notice, TFile, TFolder, setIcon, type App, type TAbstractFile, type HoverParent } from "obsidian";
import { bindRoomOrder } from "../obsidian-room-order";
import { positions } from "./orbit-data";
import { sky, type Highlight } from "./orbit-canvas";
import type { OrbitIndex } from "./orbit-index";

type Navigation = {
  app: App;
  index: OrbitIndex;
  folders: TFolder[];
  label(entry: TAbstractFile): string;
  open(entry: TAbstractFile, newTab: boolean): void;
  swap(from: string, to: string): Promise<void>;
  expanded: Set<string>;
  motion: boolean;
};
const lanes = ["最近打开", "最近修改", "上次关联"];
const byName = new Intl.Collator("zh-CN", { numeric: true });

export async function revealGraph(app: App) {
  const { workspace } = app;
  const existing = workspace.getLeavesOfType("graph")[0];
  if (existing) {
    await workspace.revealLeaf(existing);
    workspace.setActiveLeaf(existing, { focus: true });
    return;
  }
  const host = app as App & { commands?: { executeCommandById(id: string): boolean } };
  if (!host.commands?.executeCommandById("graph:open")) new Notice("请在核心插件中启用「关系图谱」。");
}

function icon(parent: HTMLElement, name: string) {
  setIcon(parent.createSpan({ cls: "air-orbit-icon", attr: { "aria-hidden": "true" } }), name);
}

function bindFocus(button: HTMLElement, enter: (e: Event) => void, exit: () => void) {
  button.addEventListener("pointerenter", enter);
  button.addEventListener("pointerleave", exit);
  button.addEventListener("focus", enter);
  button.addEventListener("blur", exit);
}

function directory(parent: HTMLElement, folder: TFolder, order: number, nav: Navigation,
  highlight: (value: Highlight) => void) {
  const { index, label, expanded, open } = nav;
  const group = parent.createEl("section", { cls: "air-orbit-group", attr: { "aria-label": label(folder) } });
  group.dataset.path = folder.path;
  group.style.setProperty("--folder-tone", "var(--orbit-" + (order % 4) + ")");
  const heading = group.createDiv({ cls: "air-orbit-heading" });
  const door = heading.createEl("button", { cls: "air-orbit-door" });
  door.createSpan({ text: label(folder) });
  door.draggable = true;
  door.onclick = () => open(folder, false);
  const masked = !index.visible(folder);
  icon(door, masked ? "lock-keyhole" : "arrow-up-right");
  if (masked) {
    const gate = group.createEl("button", { cls: "air-orbit-gate", text: "进入后查看" });
    gate.onclick = door.onclick;
    return;
  }
  bindFocus(door, () => highlight({ folder: folder.path }), () => highlight({}));
  const items = folder.children.filter(item => index.visible(item)).sort((a, b) =>
    Number(b instanceof TFolder) - Number(a instanceof TFolder) || byName.compare(a.name, b.name));
  if (!items.length) return;
  const list = group.createDiv({ cls: "air-orbit-list" });
  const expand = items.length > 5 ? group.createEl("button", { cls: "air-orbit-more" }) : null;
  function populate() {
    const full = expanded.has(folder.path);
    list.empty();
    for (const entry of items.slice(0, full ? undefined : 5)) {
      const name = entry instanceof TFile && entry.extension === "md" ? entry.name : label(entry);
      const button = list.createEl("button", { cls: "air-orbit-item", attr: { title: name, "data-path": entry.path } });
      button.draggable = entry instanceof TFolder || (entry instanceof TFile && entry.extension === "md");
      icon(button, entry instanceof TFolder ? "folder" : "file-text");
      button.createSpan({ text: name });
      button.onclick = event => {
        if (index.visible(entry)) open(entry, event.metaKey || event.ctrlKey);
      };
      bindFocus(button, () => highlight(entry instanceof TFolder ? { folder: entry.path } : { path: entry.path }),
        () => highlight({}));
    }
    if (expand) {
      expand.empty();
      expand.setAttribute("aria-expanded", String(full));
      icon(expand, full ? "chevron-up" : "chevron-down");
      expand.createSpan({ text: full ? "收起" : "展开其余 " + (items.length - 5) + " 项" });
    }
  }
  if (expand) expand.onclick = () => {
    if (expanded.has(folder.path)) expanded.delete(folder.path); else expanded.add(folder.path);
    populate();
  };
  populate();
}

export function renderOrbit(main: HTMLElement, nav: Navigation): () => void {
  const { index, app, open } = nav, model = index.data;
  const events = new AbortController(), signal = events.signal;
  main.addClass("air-orbit");
  const grid = main.createDiv({ cls: "air-orbit-grid" });
  const center = grid.createDiv({ cls: "air-orbit-center" });
  const stage = center.createDiv({ cls: "air-orbit-stage" });
  const display = sky(stage.createEl("canvas", { attr: { "aria-hidden": "true" } }), model, nav.motion);
  const graph = stage.createEl("button", { cls: "air-orbit-graph", attr: { "aria-label": "打开完整关系图谱" } });
  if (!model.points.length) icon(graph, "network");
  graph.onclick = () => void revealGraph(app).catch(() => new Notice("无法打开关系图谱。"));
  const tip = stage.createDiv({ cls: "air-orbit-tip", attr: { "aria-hidden": "true" } });
  const hoverParent: HoverParent = { hoverPopover: null };
  tip.hidden = true;

  function note(button: HTMLButtonElement, path: string, lane?: number) {
    const file = index.resolve(path);
    if (!file) { button.remove(); return; }
    const title = file.basename;
    const group = lane === undefined ? "关联笔记" : lanes[lane];
    button.setAttribute("aria-label", group + " · " + path);
    button.onclick = event => {
      const target = index.resolve(path);
      if (target && !signal.aborted) open(target, event.metaKey || event.ctrlKey);
    };
    bindFocus(button, event => {
      if (!index.resolve(path)) return;
      display.highlight({ path, lane });
      tip.empty();
      tip.createSpan({ text: group + " · " + title });
      tip.createEl("small", { text: file.parent?.isRoot() ? file.name : file.parent?.path });
      tip.hidden = !button.classList.contains("air-star");
      if (event.type === "pointerenter" && (event as PointerEvent).metaKey) {
        app.workspace.trigger("hover-link", { event, source: "air-orbit", hoverParent,
          targetEl: button, linktext: path, sourcePath: "" });
      }
    }, () => { display.highlight({}); tip.hidden = true; });
  }

  function star(path: string, x: number, y: number, lane?: number) {
    const btn = stage.createEl("button", { cls: "air-star" });
    btn.style.left = (50 + x / 4.6) + "%";
    btn.style.top = (50 + y / 4.6) + "%";
    if (lane !== undefined) {
      btn.addClass("air-satellite");
      btn.style.setProperty("--star-tone", "var(--orbit-" + lane + ")");
    }
    note(btn, path, lane);
  }
  for (const p of model.points) if (p.hub) star(p.path, p.x, p.y);
  model.lanes.forEach((files, i) => positions(i).forEach(({ x, y }, j) => {
    if (files[j]) star(files[j], x, y, i);
  }));

  const legend = center.createEl("nav", { cls: "air-orbit-legend", attr: { "aria-label": "笔记轨道" } });
  const panel = center.createDiv({ cls: "air-orbit-panel" });
  panel.hidden = true;
  let active: HTMLButtonElement | null = null;
  function dismiss() {
    active?.setAttribute("aria-expanded", "false");
    active = null;
    panel.hidden = true;
    panel.empty();
    display.highlight({});
    tip.hidden = true;
  }
  lanes.forEach((name, lane) => {
    const trigger = legend.createEl("button", { text: name, attr: { "aria-expanded": "false" } });
    trigger.style.setProperty("--star-tone", "var(--orbit-" + lane + ")");
    bindFocus(trigger, () => display.highlight({ lane }), () => display.highlight({}));
    trigger.onclick = () => {
      const wasOpen = active === trigger;
      dismiss();
      if (wasOpen) return;
      active = trigger;
      trigger.setAttribute("aria-expanded", "true");
      panel.hidden = false;
      display.highlight({ lane });
      const origin = lane === 2 && model.origin ? index.resolve(model.origin) : null;
      const head = panel.createDiv({ cls: "air-orbit-panel-head" });
      head.createSpan({ text: origin ? "关联 · " + origin.basename : name });
      const close = head.createEl("button", { attr: { "aria-label": "关闭列表" } });
      icon(close, "x");
      close.onclick = () => { dismiss(); trigger.focus(); };
      const paths = model.lanes[lane];
      if (!paths.length) panel.createDiv({ cls: "air-orbit-empty", text: origin ? "这篇笔记还没有可显示的关联。" : "暂无可显示的笔记。" });
      const items = panel.createDiv({ cls: "air-orbit-results" });
      for (const path of paths) {
        const f = index.resolve(path);
        if (!f) continue;
        const b = items.createEl("button", { cls: "air-orbit-result" });
        b.createSpan({ text: f.basename });
        if (f.parent && !f.parent.isRoot()) b.createEl("small", { text: f.parent.path });
        note(b, path, lane);
      }
      (items.querySelector("button") ?? close).focus({ preventScroll: true });
    };
  });
  main.ownerDocument.addEventListener("pointerdown", e => {
    if (active && !panel.contains(e.target as Node) && !legend.contains(e.target as Node)) dismiss();
  }, { signal });
  center.addEventListener("keydown", e => {
    if (e.key === "Escape" && active) { const saved = active; dismiss(); saved.focus(); e.stopPropagation(); }
  }, { signal });
  nav.folders.filter(f => !index.excluded(f.path, true)).forEach((folder, order) =>
    directory(grid, folder, order, nav, display.highlight));
  bindRoomOrder(grid, nav.swap);
  return () => { events.abort(); hoverParent.hoverPopover?.unload(); display.destroy(); };
}
