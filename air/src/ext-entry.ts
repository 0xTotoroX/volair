// [INPUT] 浏览器新标签入口、当前导航类型和同窗 Air 实例。
// [OUTPUT] 展示首页，只归并本次新建的空白页。
// [POS] 浏览器首页启动；现有网页的检索与复用由 browser/tabs 处理。
// [PROTOCOL] 重载、历史、原生分组和固定页一律保留。
import { loadImportedOrder } from "./browser-migration";
import { loadBrowserBookmarks } from "./site-bookmarks";
import { mountLauncher } from "./site-launcher";

type LauncherTab = {id?:number; windowId:number; active:boolean; groupId:number; pinned:boolean; pendingUrl?:string};
declare const chrome:
  | {
      tabs: {
        getCurrent(): Promise<LauncherTab | undefined>;
        get(id: number): Promise<LauncherTab>;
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
  const navigation = performance.getEntriesByType("navigation")[0] as PerformanceNavigationTiming | undefined;
  if (navigation?.type !== "navigate") return false;
  const tab = await chrome.tabs.getCurrent();
  const tabId = tab?.id;
  if (!tab || tabId == null || tab.groupId !== -1 || tab.pinned) return false;
  const pages = await chrome.runtime.getContexts({
    contextTypes: ["TAB"], windowIds: [tab.windowId], documentUrls: [location.href],
  });
  // 同时打开多页时只向较早的标签归并，避免两页互相关闭。
  const earlier = pages.filter(page => page.frameId === 0 && page.tabId >= 0 && page.tabId < tabId);
  if (!earlier.length) return false;
  const keeper = Math.min(...earlier.map(page => page.tabId));
  const [fresh, target] = await Promise.all([chrome.tabs.getCurrent(),chrome.tabs.get(keeper)]);
  if (fresh?.id !== tabId || fresh.windowId !== tab.windowId || fresh.groupId !== -1 || fresh.pinned || fresh.pendingUrl
      || target.windowId !== tab.windowId || target.groupId !== -1 || target.pendingUrl) return false;
  if (fresh.active) await chrome.tabs.update(keeper, { active: true });
  await chrome.tabs.remove(tabId);
  return true;
}

async function start(): Promise<void> {
  const root = document.getElementById("app");
  if (!root || await reuseNewTab().catch(() => false)) return;
  try { await loadImportedOrder(localStorage); } catch { /* 无存储时仍可浏览。 */ }
  mountLauncher(root, await loadBrowserBookmarks().catch(() => null));
}
void start();
