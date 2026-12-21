// [INPUT] 普通窗口里的标签、可见原生组、临时任务和用户移出标记。
// [OUTPUT] 同窗同站候选与可复用的原生组。没有副作用。
// [POS] 原生标签栏规则。与首页的跨站任务推断相互独立。
// [PROTOCOL] 仅登记过且原站占多数的混合组可以追加，不挪用跨窗、共享或重名分组，不接管已归类网页。
type Tab = chrome.tabs.Tab;
type Group = chrome.tabGroups.TabGroup;
export type Candidate = {site:string; windowId:number; tabs:Tab[]; title:string; target?:number};

export function siteOf(tab:Tab) {
  if (tab.incognito || tab.pendingUrl || !tab.url) return;
  let url:URL;
  try { url = new URL(tab.url); } catch { return; }
  if (!/^https?:$/.test(url.protocol) || !url.hostname.includes(".") || /^[\d.]+$/.test(url.hostname)) return;
  // 只合并常见的 www 别名。不同服务、租户和非默认端口保持独立。
  return url.host.replace(/^www\./,"");
}

function siteName(site:string, tabs:Tab[]) {
  const votes = new Map<string,number>();
  for (const tab of tabs) {
    const title = tab.title?.trim() ?? "";
    const match = title.match(/(?:\s+[-–—|·]\s+|_)([\p{Script=Han}A-Za-z0-9]{2,12})$/u);
    if (!match || !/\p{Script=Han}/u.test(match[1])) continue;
    votes.set(match[1],(votes.get(match[1]) ?? 0)+1);
  }
  // 只接受多篇文章共同指向的简短站名，不能把任意文章标题写入组名。
  const popular = [...votes].filter(([,n])=>n>tabs.length/2 && n>=2);
  return popular[0]?.[0] ?? site;
}

export function normalize(name:string) {
  return name.normalize("NFKC").trim().toLowerCase().replace(/^www\./,"");
}

export function candidates(tabs:Tab[], groups:Group[], excluded:Set<number>, known=new Map<number,string>()) {
  const grouped = new Map<number,Tab[]>();
  const bySite = new Map<string,Tab[]>();
  for (const tab of tabs) {
    if (tab.groupId>=0) {
      if (!grouped.has(tab.groupId)) grouped.set(tab.groupId,[]);
      grouped.get(tab.groupId)!.push(tab);
      continue;
    }
    if (tab.id==null || tab.groupId!==-1 || tab.pinned || tab.discarded || tab.status!=="complete"
        || (tab.splitViewId ?? -1)>=0 || excluded.has(tab.id)) continue;
    const site = siteOf(tab);
    if (!site) continue;
    const key = tab.windowId+"|"+site;
    if (!bySite.has(key)) bySite.set(key,[]);
    bySite.get(key)!.push(tab);
  }
  const plans:Candidate[] = [];
  for (const items of bySite.values()) {
    const site = siteOf(items[0])!, windowId = items[0].windowId;
    const compatible = groups.filter(group=>{
      const members = grouped.get(group.id);
      if (!members?.length) return false;
      const count = members.filter(t=>siteOf(t)===site).length;
      return count===members.length || (known.get(group.id)===site && count>members.length/2);
    });
    const all = [...items,...compatible.flatMap(g=>grouped.get(g.id)!.filter(t=>siteOf(t)===site))];
    const title = siteName(site,all);
    const names = new Set([normalize(title),normalize(site)]);
    for (const g of compatible) if (g.title && known.get(g.id)===site) names.add(normalize(g.title));
    const same = groups.filter(g=>g.title && names.has(normalize(g.title)));
    if (same.length) {
      const group = same[0];
      if (same.length!==1 || group.shared || group.windowId!==windowId || !compatible.includes(group)) continue;
      plans.push({site,windowId,title:group.title!,target:group.id,tabs:items});
    } else if (items.length>=3 && !compatible.length) {
      plans.push({site,windowId,title,tabs:items});
    }
  }
  return plans;
}
