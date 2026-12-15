// [INPUT] 当前库的粘贴事件及编辑器命令。
// [OUTPUT] 独立的粘贴清理和手动排版功能，预览确认后执行一次可撤销的事务。
// [POS] 不注册保存或切换事件，不遍历文件，不写剪贴板或磁盘。
// [PROTOCOL] 必须校验原编辑器、文件和正文，关闭功能后不允许旧预览写入。
import { MarkdownView, Modal, Notice, htmlToMarkdown, parseYaml, type App, type Editor, type TFile } from "obsidian";
import type { EditorView } from "@codemirror/view";
import type { Feature } from "./features";
import { blocks, protectedAt } from "./markdown-blocks";
import { cleanPaste, isUrl } from "./paste-cleanup";
import { formatNote, planEdits, sameProperties, transactionEdits, type NoteEdit } from "./note-format";

function codeMirror(editor: Editor) { return (editor as Editor & { cm?: EditorView }).cm; }

function editing(app: App, editor: Editor, file: TFile | null) {
  const view = app.workspace.getActiveViewOfType(MarkdownView);
  return file?.extension === "md" && view?.file === file && view.editor === editor &&
    view.getMode() === "source" && codeMirror(editor)?.state.readOnly === false;
}

function paste(app: App, event: ClipboardEvent, editor: Editor) {
  const data = event.clipboardData;
  if (event.defaultPrevented || !event.cancelable || !data || data.files.length) return;
  const plain = data.getData("text/plain");
  if (!plain.trim() || isUrl(plain)) return;
  const lines = editor.getValue().split("\n");
  const kinds = blocks(lines);
  const selections = editor.listSelections();
  if (!selections.length || selections.some(({ anchor, head }) =>
    protectedAt(lines, kinds, anchor.line, anchor.ch) || protectedAt(lines, kinds, head.line, head.ch))) return;
  const html = data.getData("text/html");
  const convert = (app.vault as typeof app.vault & { getConfig(key: string): boolean }).getConfig("autoConvertHtml");
  let raw = plain;
  if (html && convert && !html.includes("<!-- obsidian -->")) {
    // 交还原生附件流程，避免吞掉截图或网页图片。
    if (/<(?:img|video|audio|table)\b/i.test(html)) return;
    raw = htmlToMarkdown(html);
    if (!raw.trim()) return;
  }
  const rows = raw.split(/\r\n?|\n/);
  const each = rows.length / selections.length;
  const changes = selections.map(({ anchor, head }, index) => {
    const [from, to] = editor.posToOffset(anchor) <= editor.posToOffset(head) ? [anchor, head] : [head, anchor];
    const chunk = Number.isInteger(each) && selections.length > 1
      ? rows.slice(index * each, (index + 1) * each).join("\n") : raw;
    const text = cleanPaste(chunk, lines[from.line], editor.getRange(from, to));
    return { from, to, text, chunk };
  });
  if (changes.every(c => c.text === c.chunk) || changes.some(c => c.chunk && !c.text)) return;
  event.preventDefault();
  if (changes.length === 1) editor.replaceSelection(changes[0].text, "input.paste");
  else editor.transaction({ changes }, "input.paste");
}

export function pasteCleanup(): Feature {
  return {
    id: "pasteCleanup", group: "笔记工具", label: "粘贴清理", icon: "clipboard-paste",
    description: "整理空白、断词和标点，接续列表与引用。",
    start(scope) {
      scope.registerEvent(scope.app.workspace.on("editor-paste", (event, editor, info) => {
        if (scope.active && editing(scope.app, editor, info.file)) paste(scope.app, event, editor);
      }));
    },
  };
}

function visible(text: string) {
  return text.replace(/\t/g, "⇥").replace(/ +$/gm, spaces => "·".repeat(spaces.length))
    .replace(/\n/g, "↵\n").replace(/\n$/, "") || "（空）";
}

class FormatPreview extends Modal {
  constructor(app: App, private file: TFile, private changes: NoteEdit[], private apply: () => void) {
    super(app);
  }

  onOpen() {
    this.modalEl.addClass("air-format-modal");
    this.setTitle("笔记排版");
    const root = this.contentEl;
    root.createDiv({ cls: "air-format-name", text: this.file.name + " · " + this.changes.length + " 处调整" });
    const list = root.createDiv({ cls: "air-format-list", attr: { tabindex: "0" } });
    let count = 0;
    const showNext = () => {
      for (const change of this.changes.slice(count, count + 40)) {
        count++;
        const row = list.createDiv({ cls: "air-format-row" });
        row.createDiv({ cls: "air-format-line", text: "第 " + change.line + " 行起" });
        for (const [side, label, text] of [["old", "原文", change.before], ["new", "排版后", change.after]]) {
          const pair = row.createDiv({ cls: "air-format-" + side });
          pair.createSpan({ text: label });
          pair.createEl("code", { text: visible(text) });
        }
      }
      if (count < this.changes.length) {
        const more = list.createEl("button", { text: "显示更多" });
        more.onclick = () => { more.remove(); showNext(); };
      }
    };
    showNext();
    const actions = root.createDiv({ cls: "air-format-actions" });
    const cancel = actions.createEl("button", { text: "取消" });
    cancel.onclick = () => this.close();
    const confirm = actions.createEl("button", { text: "应用排版", cls: "mod-cta" });
    confirm.onclick = () => {
      confirm.disabled = true;
      this.close();
      this.apply();
    };
  }
}

export function noteFormat(refreshHeaders: () => void): Feature {
  return {
    id: "noteFormat", group: "笔记工具", label: "笔记排版", icon: "align-vertical-space-between",
    description: "手动整理段落、列表、链接和属性，预览后再应用。",
    start(scope) {
      let modal: FormatPreview | undefined;
      scope.addCommand({
        id: "format-note", name: "格式化当前笔记", icon: "align-vertical-space-between",
        editorCheckCallback(checking, editor, ctx) {
          const file = ctx.file;
          if (!scope.active || !file || !editing(scope.app, editor, file)) return false;
          if (checking) return true;
          const source = editor.getValue(), path = file.path, modified = file.stat.mtime;
          let changes: NoteEdit[], formatted: string;
          try { formatted = formatNote(source); changes = planEdits(source, formatted); }
          catch { new Notice("无法安全整理这篇笔记，原文已保留。"); return true; }
          if (!changes.length) { new Notice("当前笔记无需排版。"); return true; }
          if (!sameProperties(source, formatted, parseYaml)) {
            new Notice("无法确认笔记属性值一致，已保留原文。");
            return true;
          }
          modal?.close();
          modal = new FormatPreview(scope.app, file, changes, async () => {
            // 预览期间编辑器可能自动保存同一份正文。遇到外部改动则重新预览。
            const sameFile = file.stat.mtime === modified ||
              await scope.app.vault.read(file).then(text => text.replace(/\r\n?/g, "\n") === source, () => false);
            const cm = codeMirror(editor);
            if (!scope.active || !editing(scope.app, editor, file) || file.path !== path ||
              !sameFile || !cm || editor.getValue() !== source) {
              new Notice("笔记已切换或内容有变化，请重新预览。");
              return;
            }
            const transaction = cm.state.update({
              changes: transactionEdits(source, formatted, changes), userEvent: "air.format",
            });
            if (transaction.newDoc.toString() !== formatted) {
              new Notice("编辑器未接受完整排版，原文已保留。");
              return;
            }
            cm.dispatch(transaction);
            editor.focus();
          });
          modal.setCloseCallback(() => { modal = undefined; });
          modal.open();
          return true;
        },
      });
      refreshHeaders();
      scope.register(() => { modal?.close(); queueMicrotask(refreshHeaders); });
    },
  };
}
