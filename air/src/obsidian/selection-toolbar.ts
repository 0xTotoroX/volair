// [INPUT] 当前 Markdown 编辑器的单一选区和 Obsidian 格式命令。
// [OUTPUT] 选中后出现的浮动工具栏，失焦、输入、滚动或销毁时收起。
// [POS] Air 笔记工具，按编辑器实例管理，菜单不占正文空间。
// [PROTOCOL] 保持编辑器焦点。执行前复核选区，不向后台标签派发命令。
import { ViewPlugin, type EditorView, type ViewUpdate } from "@codemirror/view";
import { MarkdownView, Notice, type App } from "obsidian";
import { ToolbarGlass } from "./toolbar-glass";
import { iconButton } from "./design";
import { runShortcut } from "./shortcuts";
import { colorEdit, placeToolbar, textBounds } from "./selection-tools";
import type { Feature } from "./features";

type Page = "main" | "heading" | "list" | "color";
type Action = readonly [icon: string, title: string, action: string];
const menus: Record<Exclude<Page, "color">, Action[]> = {
  main: [
    ["heading", "标题", "heading"],
    ["bold", "加粗", "toggle-bold"], ["italic", "斜体", "toggle-italics"],
    ["strikethrough", "删除线", "toggle-strikethrough"], ["highlighter", "高亮", "toggle-highlight"],
    ["baseline", "文字颜色", "color"], ["link", "插入链接", "insert-link"],
    ["list", "列表", "list"], ["text-quote", "引用", "toggle-blockquote"], ["code", "行内代码", "toggle-code"],
  ],
  heading: [
    ["pilcrow", "正文", "set-heading-0"], ["heading-1", "一级标题", "set-heading-1"],
    ["heading-2", "二级标题", "set-heading-2"], ["heading-3", "三级标题", "set-heading-3"],
    ["heading-4", "四级标题", "set-heading-4"], ["heading-5", "五级标题", "set-heading-5"],
    ["heading-6", "六级标题", "set-heading-6"],
  ],
  list: [
    ["list", "无序列表", "toggle-bullet-list"], ["list-ordered", "有序列表", "toggle-numbered-list"],
    ["list-checks", "任务列表", "toggle-checklist-status"],
  ],
};
const palette = [
  ["朱红", "#D45145"], ["琥珀", "#C48026"], ["松绿", "#249372"],
  ["蓝色", "#417FE2"], ["紫色", "#9165CE"], ["灰色", "#838891"],
];

// 跨行的 Range 会包含整行的块盒（含行尾空白），这里只量实际选中的文本片段。
function* selectedRects(view: EditorView, from: number, to: number) {
  const doc = view.dom.ownerDocument;
  const a = view.domAtPos(from), b = view.domAtPos(to);
  const selected = doc.createRange();
  selected.setStart(a.node, a.offset);
  selected.setEnd(b.node, b.offset);
  const root = selected.commonAncestorContainer;
  if (root.nodeType === Node.TEXT_NODE) {
    yield* selected.getClientRects();
    return;
  }
  const walker = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const part = doc.createRange();
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (!selected.intersectsNode(node) || node.parentElement?.closest('[contenteditable="false"]')) continue;
    part.selectNodeContents(node);
    if (node === a.node) part.setStart(node, a.offset);
    if (node === b.node) part.setEnd(node, b.offset);
    yield* part.getClientRects();
  }
}

class SelectionBar {
  private bar?: HTMLElement;
  private page: Page = "main";
  private frame?: number;
  private drag?: AbortController;
  private readonly doc: Document;
  private readonly win: Window;
  private readonly events = new AbortController();

  constructor(private app: App, private view: EditorView, private glass: ToolbarGlass) {
    this.doc = view.dom.ownerDocument;
    this.win = this.doc.defaultView!;
    const signal = this.events.signal;
    view.dom.addEventListener("pointerdown", e => {
      this.hide();
      if (e.button !== 0) return;
      this.drag?.abort();
      this.drag = new AbortController();
      const end = (event: PointerEvent) => {
        this.stopDrag();
        if (event.type === "pointerup") this.schedule();
      };
      const opts = { capture: true, signal: this.drag.signal };
      this.win.addEventListener("pointerup", end, opts);
      this.win.addEventListener("pointercancel", end, opts);
    }, { capture: true, signal });
    view.dom.addEventListener("keydown", e => {
      if (e.key === "Escape" && this.bar) {
        e.preventDefault();
        e.stopPropagation();
        if (this.page === "main") this.hide();
        else this.render("main");
      }
    }, { capture: true, signal });
    const follow = () => { if (this.bar) this.schedule(); };
    view.scrollDOM.addEventListener("scroll", follow, { passive: true, signal });
    this.win.addEventListener("blur", () => { this.stopDrag(); this.hide(); }, { signal });
    this.win.addEventListener("resize", follow, { signal });
  }

  update(update: ViewUpdate) {
    if (update.docChanged || update.focusChanged || update.selectionSet) this.hide();
    if (update.selectionSet && !update.docChanged && !this.drag) this.schedule();
    if (this.bar && update.geometryChanged) this.schedule();
  }

  private current() {
    const { view } = this;
    const selection = view.state.selection;
    if (selection.ranges.length !== 1 || selection.main.empty || !view.hasFocus ||
        view.state.readOnly || !view.contentDOM.isContentEditable || view.composing || !view.dom.isConnected) return false;
    const md = this.app.workspace.getActiveViewOfType(MarkdownView);
    return md?.getMode() === "source" && (md.editor as { cm?: EditorView }).cm === view;
  }

  private schedule() {
    if (this.frame !== undefined || this.view.state.selection.main.empty) return;
    this.frame = this.win.requestAnimationFrame(() => {
      this.frame = undefined;
      if (!this.current() || this.drag) return this.hide();
      if (this.bar) return this.position(this.bar);
      const { from, to } = this.view.state.selection.main;
      if (to - from <= 1024 && !this.view.state.sliceDoc(from, to).trim()) return;
      this.render("main");
    });
  }

  private render(page: Page) {
    if (!this.current()) return this.hide();
    const bar = this.bar ??= this.doc.body.createDiv({ cls: "air-selection",
      attr: { role: "group", "aria-label": "选区格式" } });
    bar.empty();
    this.page = page;
    bar.dataset.page = page;
    bar.onmousedown = e => e.preventDefault();
    const add = (icon: string, label: string, id: string, select: () => void) => {
      const button = iconButton(bar, icon, label, () => {
        if (bar.isConnected && this.current()) select();
        else this.hide();
      });
      button.dataset.action = id;
      button.title = label;
      button.tabIndex = -1;
      return button;
    };
    if (page !== "main") add("chevron-left", "返回", "back", () => this.render("main"));
    if (page === "color") {
      add("remove-formatting", "恢复默认颜色", "reset", () => this.applyColor(null));
      for (const [label, value] of palette) {
        const swatch = add("circle", label, value, () => this.applyColor(value));
        swatch.style.setProperty("--air-swatch", value);
      }
    } else {
      for (const [icon, label, id] of menus[page]) {
        add(icon, label, id, () => {
          if (id === "heading" || id === "list" || id === "color") return this.render(id);
          this.hide();
          void runShortcut(this.app, "editor:" + id).catch(() => false).then(ok => {
            if (!ok) new Notice("当前选区无法执行「" + label + "」。");
          });
        });
      }
    }
    this.position(bar);
  }

  private position(bar: HTMLElement) {
    const { view, win } = this;
    const { from, to } = view.state.selection.main;
    if (from >= view.viewport.to || to <= view.viewport.from) return this.hide();
    const selection = textBounds(selectedRects(view, from, to));
    if (!selection) return this.hide();
    const rect = view.scrollDOM.getBoundingClientRect();
    const pane = {
      left: Math.max(rect.left, 0) + 6, right: Math.min(rect.right, win.innerWidth) - 6,
      top: Math.max(rect.top, 0) + 4, bottom: Math.min(rect.bottom, win.innerHeight) - 4,
    };
    // 缩放后的分栏宽度含小数，offsetWidth 会四舍五入。窄栏主菜单排成等长的两行。
    const available = Math.max(0, Math.floor(pane.right - pane.left));
    const limit = this.page === "main" && available < 350 ? 186 : available;
    bar.style.maxWidth = Math.min(available, limit) + "px";
    const pos = placeToolbar(pane, selection, bar.offsetWidth, bar.offsetHeight);
    if (!pos) return this.hide();
    bar.style.left = pos.left + "px";
    bar.style.top = pos.top + "px";
    this.glass.show(bar, view.contentDOM);
  }

  private applyColor(color: string | null) {
    this.hide();
    const { view } = this;
    const { from, to } = view.state.selection.main;
    const line = view.state.doc.lineAt(from);
    if (to > line.to) { new Notice("请在同一行内选择要调整颜色的文字。"); return; }
    const edit = colorEdit(line.text, from - line.from, to - line.from, color);
    if (!edit) { new Notice("请选择完整的文字颜色范围。"); return; }
    view.dispatch({
      changes: { from: line.from + edit.from, to: line.from + edit.to, insert: edit.insert },
      selection: { anchor: line.from + edit.start, head: line.from + edit.end },
      userEvent: "input.format",
    });
  }

  private stopDrag() { this.drag?.abort(); this.drag = undefined; }
  private hide() {
    if (this.frame !== undefined) this.win.cancelAnimationFrame(this.frame);
    this.frame = undefined;
    if (this.bar) this.glass.hide(this.bar);
    this.bar?.remove();
    this.bar = undefined;
  }

  destroy() { this.events.abort(); this.stopDrag(); this.hide(); }
}

export function selectionToolbar(): Feature {
  return {
    id: "selectionToolbar", group: "笔记工具", label: "浮动工具栏", icon: "text-select",
    description: "选中文字后显示格式按钮，按 Esc 收起。",
    start(scope) {
      const glass = new ToolbarGlass();
      scope.register(() => glass.destroy());
      scope.registerEvent(scope.app.workspace.on("window-close", (_, win) => glass.close(win.document)));
      scope.registerEditorExtension(ViewPlugin.define(view => new SelectionBar(scope.app, view, glass)));
    },
  };
}
