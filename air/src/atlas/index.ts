// [INPUT] 本库真实文件对象、首页顺序与本机排除规则。
// [OUTPUT] Air 目录导图与可返回原位置的文件跳转。
// [POS] 校验文件在本库仍然存在且可读，交给宿主处理文件打开。
// [PROTOCOL] 仅使用现有文件，搜索不读取笔记正文，不创建或改写文件。
import { Notice, TFolder, TFile, type App, type TAbstractFile, type WorkspaceLeaf } from "obsidian";
import { catalog, type Entry } from "./catalog";
import { mountMap } from "./navigation";

export function mountAtlas(
  main: HTMLElement,
  app: App,
  nav: {
    folders(): TFolder[];
    label(entry: TAbstractFile): string;
    hidden(path: string, folder: boolean): boolean;
    private(path: string): boolean;
    motion(): boolean;
    graph(): Promise<void>;
    swap(from: string, to: string): Promise<void>;
  },
) {
  const { vault, workspace, metadataCache } = app;
  const root = vault.getRoot();
  const current = (e: Entry) => e === root || vault.getAbstractFileByPath(e.path) === e;
  const registry = (app as App & { viewRegistry?: { isExtensionRegistered?(extension: string): boolean } })
    .viewRegistry;
  const exclude = (e: Entry) =>
    nav.hidden(e.path, e instanceof TFolder) ||
    (e instanceof TFile && registry?.isExtensionRegistered?.(e.extension) === false);
  const data = () =>
    catalog({
      root,
      roots: nav.folders,
      entries: () => vault.getAllLoadedFiles(),
      exists: current,
      exclude,
      private: nav.private,
      title: (e) => (e === root ? vault.getName() : nav.label(e as TAbstractFile)),
      heading: (e) => {
        if (!(e instanceof TFile) || e.extension !== "md") return "";
        const cache = metadataCache.getFileCache(e);
        return [cache?.frontmatter?.title, cache?.headings?.[0]?.heading]
          .filter((v) => typeof v === "string")
          .join(" ");
      },
    });
  let opening = false;
  async function open(file: Entry, forceNew: boolean) {
    if (opening || !(file instanceof TFile) || !data().accepts(file)) return;
    opening = true;
    try {
      const existing: WorkspaceLeaf[] = [];
      if (!forceNew)
        workspace.iterateAllLeaves((leaf) => {
          if (leaf.getRoot() === workspace.rootSplit && leaf.getViewState().state?.file === file.path)
            existing.push(leaf);
        });
      const leaf = existing[0];
      if (leaf) {
        await workspace.revealLeaf(leaf);
        workspace.setActiveLeaf(leaf, { focus: true });
      } else {
        // 编辑器可能在关闭未编辑的 CRLF 笔记时将其保存为 LF。
        const preview = file.extension === "md" && (await vault.cachedRead(file)).includes("\r\n");
        if (!data().accepts(file)) return;
        await workspace
          .getLeaf("tab")
          .openFile(file, preview ? { active: true, state: { mode: "preview" } } : { active: true });
      }
    } catch {
      new Notice("无法打开文件，请确认路径及文件类型。");
    } finally {
      opening = false;
    }
  }
  return mountMap(main, { data, open, motion: nav.motion, graph: nav.graph, swap: nav.swap });
}
