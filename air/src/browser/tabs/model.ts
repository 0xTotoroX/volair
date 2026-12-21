// [INPUT] 各窗口内的网页、浏览器组名、用户本次会话的任务名。
// [OUTPUT] 临时分组及完整网址相同的候选。只返回视图数据。
// [POS] 标签管理纯规则。不调用浏览器，不读取正文或收藏。
// [PROTOCOL] 用户归属优先。域名和时间都不能单独决定任务。
export type Page = {
  id:number; index:number; windowId:number; groupId:number; url:string; title:string;
  openerTabId?:number; lastAccessed:number; discarded:boolean; pinned:boolean;
  task?:string; native?:string;
};
export type Section = { id:string; title:string; pages:Page[] };

export function samePage(page:Page, tab:chrome.tabs.Tab) {
  return page.id === tab.id && page.windowId === tab.windowId && page.groupId === tab.groupId
    && page.url === tab.url && !tab.pendingUrl && !tab.incognito;
}

export function duplicateSets(pages:Page[]) {
  const groups = new Map<string,Page[]>();
  for (const p of pages) {
    const key = JSON.stringify([p.windowId,p.groupId,p.task ?? "",p.url]);
    const group = groups.get(key) ?? [];
    group.push(p);
    groups.set(key,group);
  }
  return Array.from(groups.values()).filter(group => group.length > 1);
}

const noise = new Set("the and for with from com www search video index home new page docs 登录 首页 视频 搜索 文档 主页 官网".split(" "));
let segmenter:Intl.Segmenter;

function keywords(page:Page) {
  // 站点名和常见的标题尾缀容易把不同任务混在一起。
  const host = new URL(page.url).hostname;
  const domain = host.split(".");
  const title = page.title.slice(0,180).replace(/\s+(?:[-–—|·])\s+[^|–—-]{1,32}$/, "");
  const tokens = new Map<string,string>();
  segmenter ??= new Intl.Segmenter("zh",{granularity:"word"});
  for (const {segment,isWordLike} of segmenter.segment(title)) {
    if (!isWordLike || segment.length < (/\p{Script=Han}/u.test(segment) ? 2 : 3) || /^\d+$/.test(segment)) continue;
    const key = segment.toLowerCase();
    if (!noise.has(key) && !domain.includes(key)) tokens.set(key,segment);
  }
  return {host,tokens};
}

// 只比较同一窗口内最近的相关条目。一个置信度较低的链接不能把两条任务链串到一起。
function infer(pages:Page[]) {
  const hosts = new Map<number,string>();
  const byWord = new Map<string,Page[]>();
  const result = new Map<number,Section>();
  if (pages.length<2) return result;
  for (const page of pages) {
    const {host,tokens:words} = keywords(page);
    hosts.set(page.id,host);
    const candidates = new Map<Page,string[]>();
    for (const word of words.keys()) {
      const matches = byWord.get(word) ?? [];
      for (const other of matches) {
        const common = candidates.get(other) ?? [];
        common.push(word);
        candidates.set(other,common);
      }
      matches.unshift(page);
      if (matches.length > 16) matches.pop();
      byWord.set(word,matches);
    }
    let best = 0;
    let match:Page | undefined;
    let label = "";
    for (const [other,shared] of candidates) {
      if (other.url === page.url) continue;
      const related = other.id === page.openerTabId || page.id === other.openerTabId
        || (page.openerTabId != null && other.openerTabId === page.openerTabId);
      const recent = page.lastAccessed > 0 && other.lastAccessed > 0
        && Math.abs(page.lastAccessed-other.lastAccessed) < 10*60_000;
      if (!related && !(recent && shared.length >= 2 && host!==hosts.get(other.id))) continue;
      const task = result.get(other.id);
      if (task && !shared.some(word => task.title.toLowerCase() === word)) continue;
      const score = (related ? 10 : 0) + shared.length;
      if (score <= best) continue;
      best = score;
      match = other;
      label = words.get(shared[0])!;
    }
    if (!match) continue;
    const section = result.get(match.id) ?? {id:"related:"+match.id,title:label,pages:[]};
    result.set(match.id,section);
    result.set(page.id,section);
  }
  return result;
}

export function sections(pages:Page[]):Section[] {
  const windows = new Map<number,Page[]>();
  for (const page of pages) {
    if (!windows.has(page.windowId)) windows.set(page.windowId,[]);
    windows.get(page.windowId)!.push(page);
  }
  return Array.from(windows,([win,items])=>{
    items.sort((a,b)=>b.lastAccessed-a.lastAccessed || a.id-b.id);
    const auto = infer(items.filter(p=>p.groupId < 0 && !p.task && !p.pinned));
    const groups = new Map<string,Section>();
    const singles:Page[] = [];
    for (const p of items) {
      const group = p.groupId >= 0 ? {id:"native:"+p.groupId,title:p.native || "浏览器分组",pages:[]}
        : p.task ? {id:"task:"+p.task,title:p.task,pages:[]} : auto.get(p.id);
      if (!group) { singles.push(p); continue; }
      if (!groups.has(group.id)) groups.set(group.id,group);
      groups.get(group.id)!.pages.push(p);
    }
    const ordered = Array.from(groups.values());
    if (singles.length) ordered.push({id:"single",title:ordered.length ? "其他标签" : "",pages:singles});
    return ordered.map(g=>({...g,id:win+":"+g.id}));
  }).flat();
}
