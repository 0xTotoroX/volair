import { loadImportedOrder } from "./browser-migration";
import { defaultBookmarks, loadBrowserBookmarks } from "./site-bookmarks";
import { mountLauncher } from "./site-launcher";

declare const chrome:
  | {
      tabs: {
        getCurrent(): Promise<{ id?: number; windowId: number; active: boolean } | undefined>;
        update(id: number, changes: { active: boolean }): Promise<unknown>;
        remove(id: number): Promise<void>;
      };
      runtime: {
        getContexts(filter: { contextTypes: string[]; windowIds: number[]; documentUrls: string[] }): Promise<{ tabId: number; frameId: number }[]>;
      };
    }
  | undefined;

// 只在空白的新标签页复用同窗口已有的 Air。带历史或参数的页面保留原用途。
async function reuseNewTab(): Promise<boolean> {
  if (typeof chrome === "undefined" || !chrome.runtime?.getContexts || history.length !== 1 || location.search || location.hash) return false;
  const tab = await chrome.tabs.getCurrent();
  const tabId = tab?.id;
  if (!tab || tabId == null) return false;
  const pages = await chrome.runtime.getContexts({
    contextTypes: ["TAB"], windowIds: [tab.windowId], documentUrls: [location.href],
  });
  // 同时打开多页时只向较早的标签归并，避免两页互相关闭。
  const earlier = pages.filter(page => page.frameId === 0 && page.tabId >= 0 && page.tabId < tabId);
  if (!earlier.length) return false;
  const keeper = Math.min(...earlier.map(page => page.tabId));
  if ((await chrome.tabs.getCurrent())?.active) await chrome.tabs.update(keeper, { active: true });
  await chrome.tabs.remove(tabId);
  return true;
}

async function start(): Promise<void> {
  const root = document.getElementById("app");
  if (!root || await reuseNewTab().catch(() => false)) return;
  await loadImportedOrder(localStorage).catch(() => {});
  const launcher = mountLauncher(root);
  try {
    launcher.show(await loadBrowserBookmarks());
  } catch {
    launcher.show(defaultBookmarks);
    launcher.error("暂时无法读取个人收藏，正在显示默认网站。");
  }
}
void start();
