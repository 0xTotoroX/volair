// [INPUT] 文件系统、原生拖放事件和功能作用域。
// [OUTPUT] 可单独启停的跨应用拖放、单栏越界交接与原有快捷命令。
// [POS] macOS 专用功能，关闭时释放监听器、计时器和命令。
// [PROTOCOL] 保留默认库内移动行为及多选保护。
import { FileSystemAdapter, Notice, TFile, TFolder, type Plugin } from "obsidian";
import type { Feature, FeatureScope } from "./obsidian/features";
import { lstatSync } from "node:fs";
import { provideDrag } from "./obsidian/navigation/drag";

const airItemRow = ".air-exhibit[data-path], .air-orbit-item[data-path], .air-entries button[data-path]";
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

export function dragFeatures(host: Plugin): Feature[] {
  if (process.platform !== "darwin" || !(host.app.vault.adapter instanceof FileSystemAdapter)) return [];
  return [{
    id: "nativeDrag", group: "文件拖放", label: "跨应用拖放", icon: "move-up-right", defaultOn: true,
    description: "Air 单栏内拖动整理，拖出单栏发送文件或文件夹。其他文件侧栏可用命令切换。",
    start: registerNativeDrag,
  }];
}

async function registerNativeDrag(plugin: FeatureScope): Promise<void> {
  const adapter = plugin.app.vault.adapter;
  if (process.platform !== "darwin" || !(adapter instanceof FileSystemAdapter)) return;

  registerFolderDragCleanup(plugin);

  const remote = require("@electron/remote");
  const { webUtils } = require("electron");
  const contents = remote.getCurrentWebContents();
  const folderIcon = await remote.app.getFileIcon(adapter.getBasePath(), { size: "small" });
  if (!plugin.active) return;
  if (folderIcon.isEmpty()) throw new Error("无法读取系统文件夹图标");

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
  if (!plugin.active) return;

  let sidebarExternalDrag = false;
  plugin.action("toggle-drag-mode", "切换跨应用拖放模式", () => {
    sidebarExternalDrag = !sidebarExternalDrag;
    new Notice(sidebarExternalDrag ? "拖放：跨应用" : "拖放：库内移动");
  });

  let outgoingPath: string | null = null;
  function start(absolutePath: string, isFolder: boolean) {
    outgoingPath = absolutePath;
    try {
      contents.startDrag({ file: absolutePath, icon: isFolder ? folderIcon : noteIcon });
    } catch {
      outgoingPath = null;
      new Notice("拖放启动失败，请使用右键菜单复制绝对路径。");
    }
  }
  provideDrag(plugin, entry => {
    if (!plugin.active || plugin.app.vault.getAbstractFileByPath(entry.path) !== entry) return;
    try {
      const absolute = adapter.getFullPath(entry.path);
      const stat = lstatSync(absolute);
      const folder = entry instanceof TFolder;
      if (!(folder ? stat.isDirectory() : entry instanceof TFile && stat.isFile())) throw Error();
      start(absolute, folder);
    } catch { new Notice("文件或文件夹已变化，请重新拖动。"); }
  });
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
    start(absolutePath, isFolder);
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
