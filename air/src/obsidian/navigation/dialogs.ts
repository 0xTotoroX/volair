// [INPUT] 选中对象、当前目录与共享隐私规则。
// [OUTPUT] 新建、改名、移动及回收站确认对话框。
// [POS] 只收集用户意图，关闭或取消不触发写入。
// [PROTOCOL] 菜单与弹窗期间不按路径重新绑定对象。
import { Modal, Setting, SuggestModal, type TAbstractFile as Item, type TFolder } from "obsidian";
import type { Library } from "../library";
import { capture, type Change } from "./changes";
import { folder, publicItem } from "./model";

export type Submit = (change: Change) => void;
export function nameDialog(ctx: Library, parent: TFolder, kind: "folder" | "note" | "rename",
  submit: Submit, item?: Item) {
  const modal = new Modal(ctx.app);
  const destination = capture(parent), source = item && capture(item);
  const label = kind === "rename" ? "重命名" : kind === "note" ? "新建笔记" : "新建文件夹";
  modal.contentEl.addClass("air-modal");
  modal.setTitle(label);
  modal.contentEl.createEl("p", { text: parent.isRoot() ? ctx.app.vault.getName() : parent.path });
  const input = modal.contentEl.createEl("input", {
    cls: "air-navigation-name", attr: { type: "text", "aria-label": "名称", placeholder: "名称" },
  });
  input.value = item?.name ?? "";
  const confirm = () => {
    const name = input.value.trim();
    if (!name) { input.focus(); return; }
    modal.close();
    if (kind === "rename") {
      if (source && name !== source.item.name) submit({ kind, source, name });
    } else submit({ kind, parent: destination, name });
  };
  input.onkeydown = e => {
    if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); confirm(); }
  };
  new Setting(modal.contentEl).addButton(b => b.setButtonText("取消").onClick(() => modal.close()))
    .addButton(b => b.setButtonText(kind === "rename" ? "重命名" : "新建").setCta().onClick(confirm));
  modal.onOpen = () => {
    input.focus();
    const dot = input.value.lastIndexOf(".");
    input.setSelectionRange(0, item && !folder(item) && dot > 0 ? dot : input.value.length);
  };
  return modal;
}

export function trashDialog(ctx: Library, items: Item[], submit: Submit) {
  const modal = new Modal(ctx.app);
  const sources = items.map(capture);
  modal.setTitle("将 " + items.length + " 项移入库内回收站？");
  const list = modal.contentEl.createEl("ul", { cls: "air-navigation-trash" });
  for (const { path } of sources) list.createEl("li", { text: path });
  if (items.some(folder)) modal.contentEl.createEl("p", { text: "文件夹中的所有内容也将移入回收站。" });
  new Setting(modal.contentEl).addButton(b => b.setButtonText("取消").onClick(() => modal.close()))
    .addButton(b => b.setButtonText("移入回收站").setWarning().onClick(() => {
      modal.close();
      submit({ kind: "trash", sources });
    }));
  return modal;
}

type Destination = ReturnType<typeof capture<TFolder>>;
export class MoveDialog extends SuggestModal<Destination> {
  private sources;
  constructor(private ctx: Library, items: Item[], private submit: Submit) {
    super(ctx.app);
    this.sources = items.map(capture);
    this.setPlaceholder("移至文件夹…");
  }
  getSuggestions(value: string) {
    const vault = this.ctx.app.vault, root = vault.getRoot();
    const match = value.trim().toLowerCase();
    const paths = vault.getAllLoadedFiles().filter(folder).filter(f => f !== root &&
      f.path.toLowerCase().includes(match) && publicItem(this.ctx, f) &&
      !this.sources.some(s => s.item === f || f.path.startsWith(s.path + "/")));
    paths.sort((a, b) => a.path.localeCompare(b.path, "zh-CN"));
    if (!match || vault.getName().toLowerCase().includes(match) || match === "/") paths.unshift(root);
    return paths.map(capture);
  }
  renderSuggestion({ item, path }: Destination, el: HTMLElement) {
    el.textContent = item.isRoot() ? this.ctx.app.vault.getName() + " /" : path;
  }
  onChooseSuggestion(parent: Destination) {
    this.submit({ kind: "move", sources: this.sources, parent });
  }
}
