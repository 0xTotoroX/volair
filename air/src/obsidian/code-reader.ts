// [INPUT] Obsidian FileView、库内文本、宿主 Prism 与本库的扩展名设置。
// [OUTPUT] 只读预览、代码行号及可独立释放的扩展名关联。
// [POS] 主插件持有视图，功能开关只控制新文件的打开方式。
// [PROTOCOL] 不写源文件，不把代码、HTML 或 Markdown 当成页面渲染。
import { FileView, loadPrism, Modal, Notice, Setting, type Plugin, type TFile } from "obsidian";
import { EditorState, type Range } from "@codemirror/state";
import { Decoration, EditorView, lineNumbers } from "@codemirror/view";
import type { AirConfig } from "./config";
import { FeatureScope, type Feature } from "./features";
import { language, parseExtensions, readerOptions, tokenRanges, type ReaderOptions } from "./code-format";

const viewType = "air-code";
const maxHighlight = 512 * 1024;

async function highlight(source: string, lang: string) {
  if (!source || source.length > maxHighlight) return Decoration.none;
  try {
    const prism = await loadPrism();
    if (!Object.hasOwn(prism.languages, lang)) return Decoration.none;
    const grammar = prism.languages[lang];
    if (!grammar || typeof grammar !== "object") return Decoration.none;
    const tokens = prism.tokenize(source, grammar);
    const ranges: Range<Decoration>[] = [];
    const length = tokenRanges(tokens, (type, from, to) => {
      ranges.push(Decoration.mark({ class: "token " + type }).range(from, to));
    });
    if (length === source.length) return Decoration.set(ranges, true);
  } catch {
    // 缺少语法或分词失败时仍可阅读纯文本。
  }
  return Decoration.none;
}

class CodeView extends FileView {
  private revision = 0;
  private reader?: EditorView;
  constructor(leaf: FileView["leaf"], private config: AirConfig) { super(leaf); }
  getViewType() { return viewType; }
  getIcon() { return "file-code-2"; }
  getDisplayText() { return this.file?.name ?? "代码预览"; }

  onload() {
    super.onload();
    this.contentEl.addClass("air-code-reader");
    this.registerEvent(this.app.vault.on("modify", file => {
      if (file === this.file) void this.refresh(this.file);
    }));
    this.register(() => this.clearReader());
  }

  async onLoadFile(file: TFile) {
    this.clearReader();
    await this.refresh(file);
  }

  async onUnloadFile() { this.clearReader(); }

  private clearReader() {
    this.revision++;
    this.reader?.destroy();
    this.reader = undefined;
    this.contentEl.empty();
  }

  async refresh(file: TFile) {
    const revision = ++this.revision;
    const root = this.contentEl;
    try {
      const source = (await this.app.vault.read(file)).replace(/\r\n?/g, "\n");
      if (revision !== this.revision) return;
      const colors = await highlight(source, language(file.extension));
      if (revision !== this.revision) return;
      const options = readerOptions(this.config.option("codeOptions"));
      const { scrollLeft = 0, scrollTop = 0 } = this.reader?.scrollDOM ?? {};
      this.reader?.destroy();
      root.empty();
      this.reader = new EditorView({
        parent: root, doc: source,
        extensions: [
          EditorState.readOnly.of(true), EditorView.editable.of(false),
          EditorView.contentAttributes.of({ tabindex: "0", "aria-readonly": "true", "aria-label": "代码预览" }),
          EditorView.decorations.of(colors), options.showLineNumbers ? lineNumbers() : [],
        ],
      });
      this.reader.scrollDOM.scrollTo(scrollLeft, scrollTop);
    } catch {
      if (revision !== this.revision) return;
      this.clearReader();
      root.setText("无法读取文件，请检查文件后重新打开。");
    }
  }
}

class ReaderSettings extends Modal {
  constructor(host: Plugin, private draft: ReaderOptions, private save: (next: ReaderOptions) => Promise<void>) {
    super(host.app);
  }
  onOpen() {
    this.contentEl.addClass("air-modal");
    this.setTitle("代码预览");
    new Setting(this.contentEl).setName("显示代码行号").addToggle(input =>
      input.setValue(this.draft.showLineNumbers).onChange(value => { this.draft.showLineNumbers = value; }));
    new Setting(this.contentEl).setName("文件扩展名");
    const input = this.contentEl.createEl("textarea", { cls: "air-code-extensions",
      attr: { "aria-label": "文件扩展名", placeholder:"js, ts, py", "aria-description":"用逗号或空格分隔", rows: "3", spellcheck: "false" } });
    input.value = this.draft.extensions;
    new Setting(this.contentEl).addButton(button => button.setButtonText("保存").setCta().onClick(async () => {
      const extensions = parseExtensions(input.value);
      if (!extensions.length) {
        new Notice("请填写有效的扩展名，排除笔记、白板和数据库。");
        return;
      }
      button.setDisabled(true);
      try {
        await this.save({ ...this.draft, extensions: extensions.join(",") });
        this.close();
      } catch {
        new Notice("无法保存，请检查扩展名是否被其他插件占用。");
        button.setDisabled(false);
      }
    }));
  }
}

function bind(scope: FeatureScope, options: ReaderOptions): FeatureScope {
  const extensions = parseExtensions(options.extensions);
  if (!extensions.length) throw Error("扩展名无效");
  const group = scope.addChild(new FeatureScope(scope));
  const conflicts = [];
  for (const extension of extensions) {
    try { group.registerExtensions([extension], viewType); }
    catch { conflicts.push(extension); }
  }
  if (conflicts.length === extensions.length) {
    scope.removeChild(group);
    throw Error("文件扩展名已被占用");
  }
  if (conflicts.length) new Notice("已跳过被占用的扩展名：" + conflicts.join(", "));
  return group;
}

export function codeReader(host: Plugin, config: AirConfig): Feature {
  host.registerView(viewType, leaf => new CodeView(leaf, config));
  const options = () => readerOptions(config.option("codeOptions"));
  let current: { scope: FeatureScope; group: FeatureScope } | undefined;
  async function save(next: ReaderOptions) {
    const previous = options();
    const active = current;
    const rebind = active && previous.extensions !== next.extensions;
    if (rebind) active.scope.removeChild(active.group);
    try {
      if (rebind) active.group = bind(active.scope, next);
      await config.saveOption("codeOptions", next);
    } catch (error) {
      if (rebind && active.scope.active) {
        if (active.group.active) active.scope.removeChild(active.group);
        active.group = bind(active.scope, previous);
      }
      throw error;
    }
    if (previous.showLineNumbers !== next.showLineNumbers) {
      for (const { view } of host.app.workspace.getLeavesOfType(viewType)) {
        if (view instanceof CodeView && view.file) void view.refresh(view.file);
      }
    }
  }
  return {
    id: "codeReader", label: "代码预览", group: "笔记工具", icon: "file-code-2",
    configure: () => new ReaderSettings(host, options(), save).open(),
    start(scope) {
      current = { scope, group: bind(scope, options()) };
      scope.register(() => { current = undefined; });
    },
  };
}
