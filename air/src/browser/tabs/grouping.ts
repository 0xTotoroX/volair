// [INPUT] 选项页明确启用、普通标签导航、移出分组和浏览器恢复事件。
// [OUTPUT] 按站点复用或创建浏览器原生组，保留选中页及已有分组。
// [POS] 事件后台唯一的原生分组写入点，不安装网页脚本。
// [PROTOCOL] 先在本机登记防重标记，再创建。专用版核对保存列表，纯扩展保留原防重规则。
import { preferences, tabKey, taskPrefix } from "./preferences";
import { candidates, normalize, siteOf, type Candidate } from "./site-groups";
import { retryAlarm, savedGroups, verifierEnabled } from "./saved-groups";

export const excludedPrefix = "air.detached.";
const prefix = "air.group.";
const sitePrefix = prefix+"site.";
const namePrefix = prefix+"name.";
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
    return {id,site,name:namePrefix+await key(titles.get(id)!),host:site && sitePrefix+await key(site)};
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
type Checked = {priorName?:string; priorSite?:string|boolean; closed:number};
let closed = 0;
async function apply(plan:Candidate, checked?:Checked) {
  const fresh = (await snapshot()).find(p=>p.windowId===plan.windowId && p.site===plan.site);
  if (!fresh || fresh.target!==plan.target || fresh.title!==plan.title
      || fresh.tabs.length!==plan.tabs.length || fresh.tabs.some((t,i)=>t.id!==plan.tabs[i].id || t.url!==plan.tabs[i].url)) return;
  const site = sitePrefix+await token(plan.site);
  const name = namePrefix+await token(plan.title);
  const saved = await chrome.storage.local.get([site,name]);
  const oldName = saved[site];
  if (saved[name] && saved[name]!==site && saved[name]!==true) return;
  if (checked && (closed!==checked.closed || oldName!==checked.priorName || saved[name]!==checked.priorSite)) return;
  if (plan.target==null && !checked && (verifierEnabled() || oldName || saved[name])) return;
  const renamed = oldName && oldName!==name;
  if (renamed && (!checked || (await chrome.storage.local.get(oldName))[oldName]!==site)) return;
  const register = !oldName || renamed;
  if (register) await chrome.storage.local.set({[site]:name,[name]:site});
  const tabIds = fresh.tabs.map(t=>t.id!) as [number,...number[]];
  let created = false;
  try {
    // 写入前重新看一眼浏览器，以免在存储等待期间把手动分组或导航中的页移走。
    const [tabs,groups] = await Promise.all([
      Promise.all(tabIds.map(id=>chrome.tabs.get(id))),chrome.tabGroups.query({}),
    ]);
    if (checked && checked.closed!==closed) return;
    if (tabs.some((t,i)=>t.status!=="complete" || t.pendingUrl || t.windowId!==plan.windowId || t.groupId!==-1 || t.pinned || t.discarded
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
    if (renamed && created) await chrome.storage.local.remove(oldName);
    if (register && plan.target==null && !created) {
      await chrome.storage.local.remove([site,name].filter(key=>saved[key]===undefined));
      if (Object.keys(saved).length) await chrome.storage.local.set(saved);
    }
  }
}

async function commit(plan:Candidate,checked?:Checked) {
  // 本机核对不持锁。写入时重新检查开关、窗口、组及每个候选页。
  await navigator.locks.request(tabKey,async()=>{
    if ((await preferences()).group) await apply(plan,checked);
  }).catch(()=>{}); // 用户正在拖动或关闭标签，下次导航再核对。
}

let probe = false;
// 同一批散页等候复查时，浏览其他网站无需重复启动工具。绝不缓存“可以新建”。
let waitingFor = "";
async function run() {
  if (!(await preferences()).group) { waitingFor = ""; return false; }
  const plans = await snapshot();
  if (!verifierEnabled()) {
    for (const plan of plans) await commit(plan);
    return false;
  }
  // 先追加仍在窗口内的组。只在需要新建时核对已保存列表，多个站点共用一次快照。
  for (const plan of plans) if (plan.target!=null) await commit(plan);
  const pending = plans.filter(plan=>plan.target==null);
  if (!pending.length && !probe) { waitingFor = ""; return false; }
  probe = false;
  const start = closed;
  const keys = await Promise.all(pending.map(async p=>({host:await token(p.site),title:await token(p.title)})));
  const saved = keys.length ? await chrome.storage.local.get(keys.flatMap(k=>[sitePrefix+k.host,namePrefix+k.title])) : {};
  const proofs = keys.map(k=>({priorName:saved[sitePrefix+k.host],priorSite:saved[namePrefix+k.title],closed:start}));
  const checks = keys.map(({host,title},i)=>{
    const names = new Set([host,title]);
    const prior = proofs[i].priorName;
    if (prior) names.add(typeof prior==="string" && prior.startsWith(namePrefix) ? prior.slice(namePrefix.length) : "");
    return [...names];
  });
  const batch = JSON.stringify([checks,pending.map(p=>p.tabs.map(t=>t.id)),start]);
  if (batch===waitingFor) return true;
  waitingFor = "";
  const present = await savedGroups(checks,proofs.map(p=>!!(p.priorName || p.priorSite)));
  if (!present || start!==closed) return pending.length>0;
  if (present.length && present.every(Boolean)) waitingFor = batch;
  for (let i=0;i<pending.length;i++) if (!present[i]) await commit(pending[i],proofs[i]);
  return present.some(Boolean);
}

let timer:ReturnType<typeof setTimeout> | undefined;
let running=false, again=false;
async function flush() {
  if (running) { again=true; return; }
  running=true;
  try {
    const wait = await run();
    // 从已保存菜单删除一个未打开的组不会触发扩展事件。只有仍在等候建组的页面需要复查。
    if (verifierEnabled() && chrome.alarms) {
      const exists = await chrome.alarms.get(retryAlarm);
      if (wait && !exists) await chrome.alarms.create(retryAlarm,{delayInMinutes:1});
      if (!wait && exists) await chrome.alarms.clear(retryAlarm);
    }
  } finally {
    running=false;
    if (again) { again=false; scheduleGroups(); }
  }
}

function scheduleGroups() {
  clearTimeout(timer);
  timer = setTimeout(()=>void flush().catch(()=>{}),500);
}

// 手动组也可能被浏览器留在已保存列表中。只保留组名摘要，重新打开原组时允许复用。
function rememberClosed(group:chrome.tabGroups.TabGroup) {
  closed++;
  if (verifierEnabled()) scheduleGroups();
  const title = group.title?.trim();
  if (!title || group.shared) return;
  void navigator.locks.request(tabKey,async()=>{
    if (!(await preferences()).group) return;
    const name = namePrefix+await token(title);
    if (!(await chrome.storage.local.get(name))[name]) await chrome.storage.local.set({[name]:true});
  }).catch(()=>{});
}
function watchClosed() {
  const event = chrome.tabGroups?.onRemoved;
  if (event && !event.hasListener(rememberClosed)) event.addListener(rememberClosed);
}
export function retryGrouping() {
  waitingFor = "";
  if (verifierEnabled()) scheduleGroups();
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
  chrome.runtime.onInstalled.addListener(()=>{ probe=verifierEnabled(); scheduleGroups(); });
  chrome.runtime.onStartup.addListener(scheduleGroups);
  chrome.storage.local.onChanged.addListener(changes=>{
    if (changes[tabKey]) scheduleGroups();
  });
}
