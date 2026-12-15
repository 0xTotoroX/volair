// [INPUT] 选中文件和目录、Air 快捷操作与图片功能的命令提供者。
// [OUTPUT] 当前项的路径复制，以及受隐私和身份检查的快捷操作。
// [POS] 只读操作入口，文件管理由导航自己的写入保护处理。
// [PROTOCOL] 展开和点击时均核对身份，不能按同名路径重新绑定。
import { Notice, type Menu, type TAbstractFile as Item, type TFile } from "obsidian";
import { addFileActions } from "../file-actions";
import type { Library } from "../library";
import { folder, publicItem } from "./model";

export function pathActions(ctx: Library, menu: Menu, items: Item[], valid: () => boolean, doc: Document) {
  const adapter = ctx.app.vault.adapter;
  const copy = async (absolute: boolean) => {
    if (!valid()) return;
    try {
      const text = items.map(item => {
        const root = item === ctx.app.vault.getRoot();
        if (!absolute) return root ? "." : item.path;
        if (root && "getBasePath" in adapter && typeof adapter.getBasePath === "function") return adapter.getBasePath();
        if (!("getFullPath" in adapter) || typeof adapter.getFullPath !== "function") throw Error();
        return adapter.getFullPath(item.path);
      }).join("\n");
      await doc.defaultView!.navigator.clipboard.writeText(text);
      new Notice(absolute ? "已复制绝对路径" : "已复制相对路径", 1500);
    } catch { new Notice("无法复制路径，请核对本地笔记库及剪贴板权限。"); }
  };
  menu.addSeparator();
  menu.addItem(i => i.setTitle("复制相对路径").setIcon("copy").onClick(() => copy(false)));
  menu.addItem(i => i.setTitle("复制绝对路径").setIcon("clipboard-copy").onClick(() => copy(true)));
}

export function fileActions(ctx: Library, target: Menu, item: Item, active: () => boolean) {
  if (folder(item) || !publicItem(ctx, item)) return;
  const path = item.path;
  addFileActions(ctx.app, target, item as TFile, () =>
    active() && item.path === path && publicItem(ctx, item));
}
