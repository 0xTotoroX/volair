import { FileSystemAdapter, Notice, TFile, TFolder, type Plugin } from "obsidian";
import { lstatSync } from "node:fs";

const airItemRow = ".air-exhibit[data-path], .air-entries button[data-path]";
const itemRow = [
  airItemRow,
  ".nn-folder[data-path]",
  ".nav-folder-title[data-path]",
  ".nn-file[data-path]",
  ".nav-file-title[data-path]",
].join(", ");

type FolderDragManager = {
  hoverEl: HTMLElement | null;
  hoverClass: string;
  updateHover(element: HTMLElement | null, className: string): void;
};

function registerFolderDragCleanup(plugin: Plugin): void {
  const app = plugin.app as Plugin["app"] & { dragManager?: FolderDragManager };
  const drag = app.dragManager;
  if (typeof drag?.updateHover !== "function") return;

  const hoveredFolder = () => {
    const folder = drag.hoverEl;
    return drag.hoverClass === "is-being-dragged-over" &&
      folder?.matches(".nav-folder, .nav-folder-title") &&
      folder.closest(".workspace-leaf-content[data-type=file-explorer]") ? folder : null;
  };
  const clearHover = () => {
    if (hoveredFolder()) drag.updateHover(null, "");
  };

  plugin.registerDomEvent(window, "dragleave", (event) => {
    const folder = hoveredFolder();
    if (!folder) return;
    const { target, relatedTarget } = event;
    if (relatedTarget instanceof Node && folder.contains(relatedTarget)) return;
    if (target === window || target === document || (target instanceof Node && folder.contains(target))) {
      clearHover();
    }
  }, true);

  // Let Obsidian process the drop before clearing its visual feedback.
  let finishTimer: number | undefined;
  const cancelFinish = () => {
    if (finishTimer === undefined) return;
    window.clearTimeout(finishTimer);
    finishTimer = undefined;
  };
  const finish = () => {
    cancelFinish();
    if (!hoveredFolder()) return;
    finishTimer = window.setTimeout(() => {
      finishTimer = undefined;
      clearHover();
    }, 0);
  };
  plugin.register(cancelFinish);
  plugin.registerDomEvent(window, "dragenter", cancelFinish, true);
  plugin.registerDomEvent(window, "drop", finish, true);
  plugin.registerDomEvent(window, "dragend", finish, true);

  // macOS can take over a drag without delivering its final DOM event.
  plugin.registerDomEvent(window, "pointerdown", clearHover, true);
  plugin.registerDomEvent(window, "pointermove", (event) => {
    if (event.buttons === 0) clearHover();
  }, true);
}

export async function registerNativeDrag(plugin: Plugin): Promise<void> {
  const adapter = plugin.app.vault.adapter;
  if (process.platform !== "darwin" || !(adapter instanceof FileSystemAdapter)) return;

  registerFolderDragCleanup(plugin);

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

  let sidebarExternalDrag = false;
  plugin.addCommand({
    id: "toggle-drag-mode",
    name: "切换跨应用拖放模式",
    callback: () => {
      sidebarExternalDrag = !sidebarExternalDrag;
      new Notice(sidebarExternalDrag ? "拖放：跨应用" : "拖放：库内移动");
    },
  });

  let outgoingPath: string | null = null;
  plugin.registerDomEvent(window, "pointerdown", () => {
    outgoingPath = null;
  }, true);

  plugin.registerDomEvent(window, "dragstart", (event) => {
    if (!event.isTrusted || event.shiftKey || event.altKey || event.metaKey || event.ctrlKey) return;

    const row = (event.target as Element | null)?.closest?.(itemRow);
    if (!row || (!sidebarExternalDrag && !row.matches(airItemRow))) return;
    const path = row.getAttribute("data-path");
    if (!path) return;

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
