// [INPUT] 新标签页搜索发起的当前会话查询和用户选择。
// [OUTPUT] 可见网页快照、明确切回、临时任务标记及收藏复用。
// [POS] 只在扩展页运行。不创建浏览器分组，不关闭已有网页。
// [PROTOCOL] 交互前复查标签、窗口、网址和权限。标题及网址不写存储。
import { samePage, type Page } from "./model";
import { preferences, tabKey, taskPrefix } from "./preferences";

const changed = "标签页已变化，请重新选择";

export async function currentPages() {
  if (!(await preferences()).enabled) return;
  const self = await chrome.tabs.getCurrent();
  if (self?.incognito || self?.windowId == null) return;
  const [tabs,groups] = await Promise.all([
    chrome.tabs.query({windowType:"normal"}),chrome.tabGroups.query({}),
  ]);
  const titles = new Map(groups.map(g=>[g.id,g.title]));
  const web = tabs.filter(t=>t.id != null && !t.incognito && !t.pendingUrl && /^https?:\/\//.test(t.url ?? ""));
  const names = await chrome.storage.session.get(web.map(t=>taskPrefix+t.id));
  const pages:Page[] = web.map(t=>{
    const name = names[taskPrefix+t.id];
    return {id:t.id!,index:t.index,windowId:t.windowId,groupId:t.groupId,url:t.url!,title:t.title ?? "",
      lastAccessed:t.lastAccessed ?? 0,openerTabId:t.openerTabId,pinned:t.pinned,discarded:!!t.discarded,
      native:titles.get(t.groupId),task:typeof name === "string" && t.groupId < 0 ? name : undefined};
  });
  pages.sort((a,b)=>Number(b.windowId===self.windowId)-Number(a.windowId===self.windowId)
    || b.lastAccessed-a.lastAccessed);
  return {windowId:self.windowId,pages};
}

async function checkPage(page:Page) {
  const actual = await chrome.tabs.get(page.id).catch(()=>undefined);
  if (!actual || !samePage(page,actual)) throw Error(changed);
}
export async function activate(page:Page) {
  const [source,config] = await Promise.all([chrome.tabs.getCurrent(),preferences(),checkPage(page)]);
  if (!source?.active || source.incognito || !config.enabled) throw Error(changed);
  const tab = await chrome.tabs.update(page.id,{active:true});
  if (!tab || tab.windowId !== page.windowId) throw Error(changed);
  if (page.windowId !== source.windowId) await chrome.windows.update(page.windowId,{focused:true});
}

export async function assign(pages:Page[],name:string) {
  const value = name.trim();
  if (!pages.length || value.length > 32 || pages.some(p=>p.windowId!==pages[0].windowId || p.groupId >= 0))
    throw Error("请选择同一窗口内尚未加入浏览器分组的网页");
  await navigator.locks.request(tabKey,async()=>{
    if (!(await preferences()).enabled) throw Error(changed);
    await Promise.all(pages.map(checkPage));
    const keys = pages.map(page=>taskPrefix+page.id);
    const existing = await chrome.storage.session.get(keys);
    if (pages.some((p,i)=>existing[keys[i]]!==p.task)) throw Error(changed);
    if (value) await chrome.storage.session.set(Object.fromEntries(keys.map(key=>[key,value])));
    else await chrome.storage.session.remove(keys);
  });
}

// 只匹配当前窗口的完整网址。这里无需查询组名、读取其他窗口或计算任务。
async function reuse(href:string, fresh:()=>boolean) {
  const [source,config] = await Promise.all([chrome.tabs.getCurrent(),preferences()]);
  if (!source?.active || source.incognito || source.groupId!==-1 || !config.enabled) return false;
  const tabs = (await chrome.tabs.query({windowId:source.windowId,groupId:-1}))
    .filter(t=>t.id!=null && t.url===href && !t.pendingUrl && !t.incognito)
    .sort((a,b)=>b.lastAccessed-a.lastAccessed);
  if (!tabs.length) return false;
  const tasks = await chrome.storage.session.get(tabs.map(t=>taskPrefix+t.id));
  const tab = tabs.find(t=>!tasks[taskPrefix+t.id]);
  if (!tab) return false;
  const [target,labels] = await Promise.all([chrome.tabs.get(tab.id!),chrome.storage.session.get(taskPrefix+tab.id)]);
  if (!fresh() || target.windowId!==source.windowId || target.groupId!==-1 || target.url!==href ||
      target.pendingUrl || labels[taskPrefix+tab.id]) return false;
  return !!await chrome.tabs.update(tab.id!,{active:true});
}

// 收藏的普通左键可以切回原页。修饰键、中键、跨窗口和任务中的网页仍由用户选择。
export function enableReuse(root:HTMLElement, onChange:(on:boolean)=>void) {
  let enabled = false, revision = 0;
  const refresh = async()=>{
    const ticket = ++revision;
    enabled = false;
    const prefs = await preferences().catch(()=>null);
    if (ticket === revision) onChange(enabled = !!prefs?.enabled);
  };
  void refresh();
  chrome.storage.local.onChanged.addListener(changes=>{ if (changes[tabKey]) void refresh(); });
  chrome.permissions.onRemoved.addListener(()=>void refresh());
  let turn = 0;
  root.addEventListener("click",event=>{
    if (!enabled || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    const link = (event.target as Element)?.closest<HTMLAnchorElement>("a.site[href]");
    if (!link || !/^https?:$/.test(link.protocol)) return;
    event.preventDefault();
    const href = link.href;
    const ticket = ++turn;
    const fresh = ()=>ticket===turn && !document.hidden && link.isConnected && link.href===href;
    void reuse(href,fresh).catch(()=>false).then(found=>{
      if (!found && fresh()) location.assign(href);
    });
  });
}
