// [INPUT] 笔记内的图片、物理修饰键和滚轮事件。
// [OUTPUT] 编辑模式可撤销的局部替换，阅读模式写入经校验的原文。
// [POS] 仅处理 Markdown 视图，不接管白板、网页或系统缩放。
// [PROTOCOL] 新增渲染模式时先验证位置映射，无法确认位置时不写。
import { MarkdownView, Modal, Notice, Setting, type App, type Editor, type TFile } from "obsidian";
import type { VaultGuard } from "./vault-guard";
import type { AirConfig } from "./config";
import type { Feature, FeatureScope } from "./features";
import { activeWheel, advance, applyEdits, keys, matchesImage, readingOffset, sizeEdit, zoomOptions, type Edit, type Zoom } from "./image-size";

class ZoomSettings extends Modal {
  constructor(app: App, private config: AirConfig) { super(app); }

  onOpen() {
    this.contentEl.addClass("air-modal");
    this.setTitle("图片缩放");
    const draft = zoomOptions(this.config.option("zoomOptions"));
    new Setting(this.contentEl).setName("按住再滚动").addDropdown(input =>
      input.addOptions(keys).setValue(draft.modifierKey).onChange(value => {
        draft.modifierKey = value as Zoom["modifierKey"];
      }));
    for (const [key, name] of [["stepSize", "每次调整（像素）"], ["initialSize", "初始宽度上限（像素）"]] as const) {
      new Setting(this.contentEl).setName(name).addText(input => {
        input.inputEl.type = "number";
        input.inputEl.min = "1";
        input.inputEl.max = "10000";
        input.setValue(String(draft[key])).onChange(value => { draft[key] = Number(value); });
      });
    }
    new Setting(this.contentEl).addButton(button => button.setButtonText("保存").setCta().onClick(async () => {
      if ([draft.stepSize, draft.initialSize].some(n => !Number.isInteger(n) || n < 1 || n > 10000)) {
        new Notice("请输入 1 到 10000 之间的整数。");
        return;
      }
      try {
        await this.config.saveOption("zoomOptions", draft);
        this.close();
      } catch { new Notice("未能保存图片缩放设置。"); }
    }));
  }
}

type LiveEditor = Editor & { cm?: { posAtDOM(node: Node): number } };
type Preview = { renderer?: { getSectionInfo?(el: HTMLElement):
  { text: string; lineStart: number; lineEnd: number } | null } };

type Batch = { text: string; edits: Map<number, Edit>; timer?: number };

// 阅读视图的磁盘写入比滚轮慢。在原文坐标上合并连续步进，逐帧显示，停手后只写一次。
class ReadingChanges {
  private pending = new Map<TFile, Batch>();
  constructor(private app: App, private guard: VaultGuard) {}

  stage(file: TFile, img: HTMLImageElement, text: string, start: number, delta: number, prefs: Zoom, table: boolean) {
    if (start < 0) return false;
    const batch: Batch = this.pending.get(file) ?? { text, edits: new Map() };
    if (batch.text !== text) return false;
    const next = advance(text, start, img.naturalWidth, delta, prefs, table, batch.edits.get(start));
    if (!next) return false;
    const width = next.insert.match(/\d+/)?.[0];
    if (!width) return false;
    batch.edits.set(start, next);
    this.pending.set(file, batch);
    img.setAttribute("width", width);
    img.closest(".image-embed")?.setAttribute("width", width);
    window.clearTimeout(batch.timer);
    batch.timer = window.setTimeout(() => this.flush(file), 100);
    return true;
  }

  private flush(file: TFile) {
    const batch = this.pending.get(file);
    if (!batch) return;
    this.pending.delete(file);
    window.clearTimeout(batch.timer);
    // 已接收的滚轮操作在收起时也要写完，和移动、批量图片与 Git 使用同一队列。
    void this.guard.run("images", { active: true }, async () => {
      if (this.app.vault.getFileByPath(file.path) !== file) return;
      await this.app.vault.process(file, current => {
        const value = applyEdits(current, batch.text, batch.edits.values());
        if (value === null) new Notice("笔记已变化，未覆盖原文。请重新调整图片。");
        return value ?? current;
      });
    }).catch(() => new Notice("图片尺寸未保存，请重试。"));
  }

  finish() { for (const file of this.pending.keys()) this.flush(file); }
}

function resize(view: MarkdownView, img: HTMLImageElement, delta: number, prefs: Zoom, reading: ReadingChanges): boolean {
  const file = view.file;
  if (!file || !view.contentEl.contains(img) || img.closest(".markdown-embed, .metadata-container, pre, code")) return false;
  const grid = img.closest("table");
  const table = !!grid || !!img.closest(".cm-table-widget");
  const src = img.closest(".image-embed")?.getAttribute("src") ?? img.getAttribute("src");
  if (view.getMode() === "source") {
    const editor = view.editor as LiveEditor;
    if (!editor.cm || !img.closest(".cm-editor")) return false;
    const target = img.closest(".image-embed") ?? img;
    const text = editor.getValue();
    let pos = editor.cm.posAtDOM(target);
    if (grid && !text.startsWith("![", pos)) {
      // 实时预览把表格渲染成一个部件。行数需要再算上未渲染的对齐分隔行。
      const first = editor.offsetToPos(pos).line;
      const images = [...grid.querySelectorAll("img")].filter(node => !node.closest(".markdown-embed"));
      pos = readingOffset(text, first, first + grid.rows.length, images.indexOf(img), images.length);
      if (!matchesImage(text, pos, src ?? "")) return false;
    }
    const change = sizeEdit(text, pos, img.naturalWidth, delta, prefs, table);
    if (!change) return false;
    editor.replaceRange(change.insert, editor.offsetToPos(change.from), editor.offsetToPos(change.to));
    return true;
  }

  const info = (view.previewMode as Preview).renderer?.getSectionInfo?.(img);
  const block = img.closest(".markdown-preview-sizer > *");
  if (!info || !block) return false;
  const images = [...block.querySelectorAll("img")].filter(node => !node.closest(".markdown-embed"));
  const text = view.getViewData().replace(/\r\n/g, "\n");
  const start = readingOffset(text, info.lineStart, info.lineEnd, images.indexOf(img), images.length);
  if (info.text !== text && !matchesImage(text, start, src ?? "")) return false;
  return reading.stage(file, img, text, start, delta, prefs, table);
}

function listen(scope: FeatureScope, config: AirConfig, guard: VaultGuard): void {
  const { workspace } = scope.app;
  const reading = new ReadingChanges(scope.app, guard);
  scope.register(() => reading.finish());
  const held = new WeakMap<Document, string>();
  const bind = (win: Window) => {
    const doc = win.document;
    scope.registerDomEvent(doc, "keydown", e => {
      if (e.code === zoomOptions(config.option("zoomOptions")).modifierKey) held.set(doc, e.code);
    }, true);
    scope.registerDomEvent(doc, "keyup", e => {
      if (held.get(doc) === e.code) held.delete(doc);
    }, true);
    scope.registerDomEvent(win, "blur", () => { held.delete(doc); });
    scope.registerDomEvent(doc, "wheel", e => {
      const key = held.get(doc);
      if (!key || e.defaultPrevented) return;
      const prefs = zoomOptions(config.option("zoomOptions"));
      if (!activeWheel(prefs, key, e)) return;
      const img = e.target as HTMLImageElement | null;
      if (img?.tagName !== "IMG" || img.closest(".canvas-node,.canvas-wrapper")) return;
      const leaf = workspace.getLeavesOfType("markdown").find(l => l.view.containerEl.contains(img));
      if (!(leaf?.view instanceof MarkdownView)) return;
      try {
        if (resize(leaf.view, img, e.deltaY, prefs, reading)) e.preventDefault();
      } catch (error) {
        console.warn("Air 无法确定图片位置", error);
      }
    }, { capture: true, passive: false });
  };
  const windows = new Set<Window>([window]);
  workspace.iterateAllLeaves(leaf => { if (leaf.view?.containerEl?.win) windows.add(leaf.view.containerEl.win); });
  windows.forEach(bind);
  scope.registerEvent(workspace.on("window-open", (_, win) => bind(win)));
}

export function imageZoom(host: App, config: AirConfig, guard: VaultGuard): Feature {
  return {
    id: "imageZoom", label: "图片滚轮缩放", group: "笔记工具", icon: "zoom-in",
    description: "在笔记中调整图片显示宽度，保留原图。", configure: () => new ZoomSettings(host, config).open(),
    start: scope => listen(scope, config, guard),
  };
}
