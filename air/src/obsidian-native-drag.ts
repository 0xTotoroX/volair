import { FileSystemAdapter, Notice, TFile, TFolder, type Plugin } from "obsidian";
import { lstatSync } from "node:fs";

const itemRow = [
  ".air-exhibit[data-path]",
  ".air-entries button[data-path]",
  ".nn-folder[data-path]",
  ".nav-folder-title[data-path]",
  ".nn-file[data-path]",
  ".nav-file-title[data-path]",
].join(", ");

export async function registerNativeDrag(plugin: Plugin): Promise<void> {
  const adapter = plugin.app.vault.adapter;
  if (process.platform !== "darwin" || !(adapter instanceof FileSystemAdapter)) return;

  let disposed = false;
  plugin.register(() => { disposed = true; });

  const remote = require("@electron/remote");
  const { webUtils } = require("electron");
  const contents = remote.getCurrentWebContents();
  const folderIcon = await remote.app.getFileIcon(adapter.getBasePath(), { size: "small" });
  if (disposed || folderIcon.isEmpty()) return;

  // macOS only needs one Markdown file to resolve the shared note icon.
  const vault = plugin.app.vault;
  const sampleNote = vault.getRoot().children.find(entry => entry instanceof TFile && entry.extension === "md")
    ?? vault.getMarkdownFiles()[0];
  let noteIcon = folderIcon;
  if (sampleNote) {
    try {
      const icon = await remote.app.getFileIcon(adapter.getFullPath(sampleNote.path), { size: "small" });
      if (!icon.isEmpty()) noteIcon = icon;
    } catch {
      // Use the folder icon if macOS cannot load the note icon.
    }
  }
  if (disposed) return;

  let externalDrag = true;
  plugin.addCommand({
    id: "toggle-drag-mode",
    name: "切换跨应用拖放模式",
    callback: () => {
      externalDrag = !externalDrag;
      new Notice(externalDrag ? "拖放：跨应用" : "拖放：库内移动");
    },
  });

  let outgoingPath: string | null = null;
  plugin.registerDomEvent(window, "pointerdown", () => {
    outgoingPath = null;
  }, true);

  plugin.registerDomEvent(window, "dragstart", (event) => {
    if (!externalDrag || !event.isTrusted || event.shiftKey || event.altKey || event.metaKey || event.ctrlKey) return;

    const row = (event.target as Element | null)?.closest?.(itemRow);
    const path = row?.getAttribute("data-path");
    if (!row || !path) return;

    const entry = plugin.app.vault.getAbstractFileByPath(path);
    const isFolder = entry instanceof TFolder;
    const isNote = entry instanceof TFile && entry.extension === "md";
    if (!isFolder && !isNote) return;
    if (
      isNote &&
      row.matches(".nn-file.nn-selected") &&
      row.ownerDocument.querySelectorAll(".nn-file.nn-selected").length > 1
    ) return;

    const absolutePath = adapter.getFullPath(entry.path);
    const stats = lstatSync(absolutePath, { throwIfNoEntry: false });
    if (!(isFolder ? stats?.isDirectory() : stats?.isFile())) return;

    event.preventDefault();
    event.stopImmediatePropagation();
    outgoingPath = absolutePath;
    try {
      contents.startDrag({ file: absolutePath, icon: isFolder ? folderIcon : noteIcon });
    } catch (error) {
      outgoingPath = null;
      console.error("原生拖放启动失败", error);
      new Notice("拖放启动失败");
    }
  }, true);

  plugin.registerDomEvent(window, "drop", (event) => {
    const path = outgoingPath;
    outgoingPath = null;
    const files = event.dataTransfer?.files;
    if (!path || files?.length !== 1) return;
    const file = files[0] as File & { path?: string };
    if ((webUtils?.getPathForFile(file) ?? file.path) !== path) return;
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);
}
