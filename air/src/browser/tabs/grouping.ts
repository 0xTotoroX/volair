// [INPUT] 选项页明确启用、普通标签导航、移出分组和浏览器恢复事件。
// [OUTPUT] 按站点复用或创建浏览器原生组，保留选中页及已有分组。
// [POS] 事件后台唯一的原生分组写入点，不安装网页脚本。
// [PROTOCOL] 先在本机登记防重标记，再创建。已关闭的组不可查询，禁止盲目重建。
import { preferences, tabKey, taskPrefix } from "./preferences";
import { candidates, normalize, siteOf, type Candidate } from "./site-groups";

export const excludedPrefix = "air.detached.";
const prefix = "air.group.";
async function token(value:string) {
  const bytes = await crypto.subtle.digest("SHA-256",new TextEncoder().encode(normalize(value)));
  return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");
}

async function snapshot() {
  const [tabs,groups] = await Promise.all([chrome.tabs.query({windowType:"normal"}), chrome.tabGroups.query({})]);
  const ids = tabs.filter(t=>t.groupId===-1 && !t.incognito && t.id!=null).map(t=>t.id!);
  const entries = await chrome.storage.session.get(ids.flatMap(id=>[taskPrefix+id,excludedPrefix+id]));
  const excluded = new Set(ids.filter(id=>entries[taskPrefix+id] || entries[excludedPrefix+id]));
  // 组里的首页关闭后，剩余文章未必还能推断出原站名。
  const known = new Map<number,string>();
  const titles = new Map(groups.filter(g=>g.title).map(g=>[g.id,g.title!]));
  const keys = new Map<string,Promise<string>>();
  const key = (value:string)=>{
    if (!keys.has(value)) keys.set(value,token(value));
    return keys.get(value)!;
  };
  // 同组最后一页可能来自外站。用组名与站点的双向记录确认归属，不依赖标签顺序。
  const pairs = await Promise.all(tabs.filter(t=>titles.has(t.groupId)).map(async tab=>{
    const id = tab.groupId, site = siteOf(tab);
    return {id,site,name:prefix+"name."+await key(titles.get(id)!),host:site && prefix+"site."+await key(site)};
  }));
  if (pairs.length) {
    const registrations = await chrome.storage.local.get([...new Set(pairs.flatMap(p=>p.host?[p.name,p.host]:[]))]);
    for (const p of pairs) {
      if (p.site && p.host && registrations[p.name]===p.host && registrations[p.host]===p.name) known.set(p.id,p.site);
    }
  }
  return candidates(tabs,groups,excluded,known);
}

// 组编号只在本次浏览器会话内有效。持久化站点和组名的摘要，不存网址、标题或标签列表。
async function apply(plan:Candidate) {
  const fresh = (await snapshot()).find(p=>p.windowId===plan.windowId && p.site===plan.site);
  if (!fresh || fresh.target!==plan.target || fresh.title!==plan.title
      || fresh.tabs.length!==plan.tabs.length || fresh.tabs.some((t,i)=>t.id!==plan.tabs[i].id || t.url!==plan.tabs[i].url)) return;
  const site = prefix+"site."+await token(plan.site);
  const name = prefix+"name."+await token(plan.title);
  const saved = await chrome.storage.local.get([site,name]);
  if (saved[site] && saved[site]!==name || saved[name] && saved[name]!==site && saved[name]!==true) return;
  if (plan.target==null && (saved[site] || saved[name])) return;
  const initial = !saved[site] && (!saved[name] || saved[name]===true);
  if (initial) await chrome.storage.local.set({[site]:name,[name]:site});
  const tabIds = fresh.tabs.map(t=>t.id!) as [number,...number[]];
  let created = false;
  try {
    // 写入前重新看一眼浏览器，以免在存储等待期间把手动分组或导航中的页移走。
    const [tabs,groups] = await Promise.all([
      Promise.all(tabIds.map(id=>chrome.tabs.get(id))),chrome.tabGroups.query({}),
    ]);
    if (tabs.some((t,i)=>t.windowId!==plan.windowId || t.groupId!==-1 || t.pinned || t.discarded
        || (t.splitViewId ?? -1)>=0 || t.url!==fresh.tabs[i].url || siteOf(t)!==plan.site)) return;
    const names = groups.filter(g=>g.title && normalize(g.title)===normalize(plan.title));
    if (plan.target!=null) {
      if (names.length!==1 || names[0].id!==plan.target || names[0].shared || names[0].windowId!==plan.windowId) return;
      await chrome.tabs.group({tabIds,groupId:plan.target});
      return;
    }
    if (names.length) return;
    const groupId = await chrome.tabs.group({tabIds,createProperties:{windowId:plan.windowId}});
    created = true;
    const group = await chrome.tabGroups.get(groupId);
    if (group.title || group.shared || group.windowId!==plan.windowId) return;
    await chrome.tabGroups.update(groupId,{title:plan.title,color:"purple"});
  } finally {
    if (initial && plan.target==null && !created) await chrome.storage.local.remove([site,name]);
  }
}

async function run() {
  if (!(await preferences()).group) return;
  for (const plan of await snapshot()) {
    // 与手动标记、停用操作共用一把锁，窗口间的并发建组也串行复核。
    await navigator.locks.request(tabKey,async()=>{
      if ((await preferences()).group) await apply(plan);
    }).catch(()=>{}); // 标签关闭或正在拖动时跳过，下一次正常导航再核对。
  }
}

let timer:ReturnType<typeof setTimeout> | undefined;
function scheduleGroups() {
  clearTimeout(timer);
  timer = setTimeout(()=>void run().catch(()=>{}),500);
}

// 手动组也可能被浏览器留在已保存列表中。只保留组名摘要，重新打开原组时允许复用。
function rememberClosed(group:chrome.tabGroups.TabGroup) {
  const title = group.title?.trim();
  if (!title || group.shared) return;
  void navigator.locks.request(tabKey,async()=>{
    if (!(await preferences()).group) return;
    const name = prefix+"name."+await token(title);
    if (!(await chrome.storage.local.get(name))[name]) await chrome.storage.local.set({[name]:true});
  }).catch(()=>{});
}
function watchClosed() {
  const event = chrome.tabGroups?.onRemoved;
  if (event && !event.hasListener(rememberClosed)) event.addListener(rememberClosed);
}
export function registerGrouping() {
  watchClosed();
  chrome.permissions.onAdded.addListener(()=>watchClosed());
  chrome.tabs.onUpdated.addListener((id,info,tab)=>{
    if (tab.incognito) return;
    if (info.groupId===-1) {
      // 用户拖出、解散或取消归组的页在本会话内保持独立。
      void chrome.storage.session.set({[excludedPrefix+id]:true});
    }
    if ((info.status==="complete" || (info.groupId ?? -1)>=0) && !tab.pinned && siteOf(tab)) scheduleGroups();
  });
  chrome.tabs.onAttached.addListener(scheduleGroups);
  chrome.runtime.onInstalled.addListener(scheduleGroups);
  chrome.runtime.onStartup.addListener(scheduleGroups);
  chrome.storage.local.onChanged.addListener(changes=>{
    if (changes[tabKey]) scheduleGroups();
  });
}
