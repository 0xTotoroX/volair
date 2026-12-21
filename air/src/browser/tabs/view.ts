// [INPUT] 首页现有搜索框、浏览器实时标签快照和会话任务。
// [OUTPUT] 任务列表、重复筛选和手动整理，点选后回到原窗口。
// [POS] 仅在搜索展开时查询；权限失效或退出即移除列表。
// [PROTOCOL] 不显示完整网页参数，不改变浏览器实际顺序。
import { el } from "../../utils";
import { activate, assign, currentPages } from "./controller";
import { duplicateSets, sections, type Page } from "./model";
import { tabKey, taskPrefix } from "./preferences";

export function tabResults(mark:(name:string,url:string)=>HTMLElement, updateSites:()=>void) {
  let data:Awaited<ReturnType<typeof currentPages>>;
  let sets:ReturnType<typeof sections> = [];
  let duplicates = new Set<number>();
  let value = "", open = false, editing = false, repeat = false, saving = false, revision = 0;
  let refreshTimer = 0;
  const batch = 64;
  let visibleCount = batch, total = 0;
  let observer:IntersectionObserver | undefined;
  const selected = new Set<number>();
  const title = el("strong",{text:"已打开"});
  const filter = el("button",{type:"button"});
  const manage = el("button",{type:"button",text:"整理"});
  const bar = el("div",{className:"tab-heading"},[title,filter,manage]);
  const input = el("input",{type:"text",placeholder:"任务名称",attrs:{
    maxlength:"32","aria-label":"任务名称",list:"air-tasks",autocomplete:"off",
  }});
  const names = el("datalist",{id:"air-tasks"});
  const clear = el("button",{type:"button",text:"移出任务"});
  const save = el("button",{type:"submit",text:"归入任务"});
  const form = el("form",{className:"tab-edit",attrs:{hidden:""}},[input,names,clear,save]);
  const notice = el("p",{className:"tab-notice",attrs:{role:"status"}});
  const list = el("div",{className:"tab-list"});
  const more = el("button",{type:"button",text:"显示更多",attrs:{hidden:""}});
  const panel = el("section",{className:"tab-results",attrs:{hidden:"","aria-label":"已打开的标签页"}},
    [bar,form,notice,list,more]);
  const cache = new WeakMap<Page,HTMLButtonElement>();
  const chosen = ()=>data?.pages.filter(p=>selected.has(p.id)) ?? [];

  function buttons() {
    save.disabled = saving || !selected.size || !input.value.trim();
    clear.disabled = saving || !chosen().some(p=>p.task);
    manage.disabled = saving;
    title.textContent = editing ? "已选 "+selected.size : "已打开";
  }
  function edit(on:boolean) {
    editing = on;
    selected.clear();
    manage.textContent = on ? "取消" : "整理";
    input.value = "";
    form.hidden = !on;
    notice.textContent = "";
  }
  // 同一次快照内输入、筛选和切换整理模式都复用已有图标。
  function tabRow(p:Page) {
    let row = cache.get(p);
    if (!row) {
      const url = new URL(p.url);
      const name = p.title || url.host;
      const parts = [p.discarded ? "休眠" : "",duplicates.has(p.id) ? "第 "+(p.index+1)+" 个标签" : "",url.host];
      row = el("button",{type:"button",className:"tab-link",attrs:{"data-tab":String(p.id)}},[
        mark(name,url.origin),el("span",{className:"site-name",text:name}),
        el("span",{className:"result-host",text:parts.filter(Boolean).join(" · ")}),
      ]);
      row.onclick = ()=>{
        if (!editing) {
          void activate(p).catch(()=>failed("标签页已变化，请重新选择"));
          return;
        }
        if (selected.has(p.id)) selected.delete(p.id);
        else selected.add(p.id);
        row!.setAttribute("aria-pressed",String(selected.has(p.id)));
        buttons();
      };
      cache.set(p,row);
    }
    const otherWindow = p.windowId!==data?.windowId;
    row.disabled = editing && (saving || p.groupId>=0 || otherWindow);
    row.title = row.disabled ? (otherWindow ? "请在所属窗口整理" : "保留浏览器分组") : p.title;
    if (editing) row.setAttribute("aria-pressed",String(selected.has(p.id)));
    else row.removeAttribute("aria-pressed");
    return row;
  }
  function render() {
    total = 0;
    if (!open || !data) { panel.hidden = true; return; }
    const words = value.toLowerCase().split(/\s+/);
    const windows = [...new Set([data.windowId,...data.pages.map(page=>page.windowId)])];
    const previous = (document.activeElement as HTMLElement)?.dataset.tab;
    const rows:HTMLElement[] = [];
    for (const group of sets) {
      const win = group.pages[0].windowId;
      const heading = [group.title,win===data.windowId ? "" : "窗口 "+(windows.indexOf(win)+1)].filter(Boolean).join(" · ");
      const pages = group.pages.filter(page=>{
        if (repeat && !duplicates.has(page.id)) return false;
        const target = (page.title+" "+page.url+" "+heading).toLowerCase();
        return words.every(word=>target.includes(word));
      });
      // 先匹配全部标题和网址，只有临近视口的结果才创建按钮和加载图标。
      const remaining = visibleCount - total;
      total += pages.length;
      if (!pages.length || remaining<=0) continue;
      if (heading) rows.push(el("h2",{text:heading}));
      for (const p of pages.slice(0,remaining)) rows.push(tabRow(p));
    }
    filter.hidden = !duplicates.size;
    filter.textContent = "重复项 "+duplicates.size;
    filter.title = "只看同一窗口、同一任务内网址完全相同的标签页";
    filter.setAttribute("aria-pressed",String(repeat));
    manage.hidden = !editing && !data.pages.some(p=>p.groupId<0 && p.windowId===data!.windowId);
    list.replaceChildren(...rows);
    more.hidden = total<=visibleCount;
    if (!more.hidden && !observer && typeof IntersectionObserver!=="undefined") {
      observer = new IntersectionObserver(entries=>{
        if (entries.some(e=>e.isIntersecting) && !more.hidden && !document.hidden) expand();
      },{rootMargin:"480px"});
      observer.observe(more);
    }
    buttons();
    panel.hidden = !editing && !repeat && !rows.length && !notice.textContent;
    if (previous) list.querySelector<HTMLButtonElement>('[data-tab="'+previous+'"]')?.focus({preventScroll:true});
  }
  function expand(all=false) {
    if (more.hidden || !open) return;
    visibleCount = all ? total : visibleCount+batch;
    render();
  }

  function failed(message:string) {
    if (!open) return;
    notice.textContent = message;
    void reload();
  }

  async function reload() {
    if (!open || document.hidden) return;
    const ticket = ++revision;
    const snapshot = await currentPages().catch(()=>undefined);
    if (ticket !== revision) return;
    const old = chosen();
    data = snapshot;
    if (!data) reset();
    else {
      watchPages(!document.hidden);
      sets = sections(data.pages);
      duplicates = new Set(duplicateSets(data.pages).flat().map(p=>p.id));
      if (!duplicates.size) repeat = false;
      for (const p of old) {
        if (!data.pages.some(t=>t.id===p.id && t.windowId===p.windowId && t.url===p.url && t.task===p.task && t.groupId===p.groupId)) {
          selected.delete(p.id);
          if (!saving) notice.textContent = "已取消选择发生变化的标签页";
        }
      }
      const existing = new Set(data.pages.filter(p=>p.windowId===data!.windowId && p.task).map(p=>p.task!));
      names.replaceChildren(...Array.from(existing,name=>new Option(name,name)));
    }
    updateSites();
  }
  function reset() {
    watchPages(false);
    observer?.disconnect();
    observer = undefined;
    more.hidden = true;
    total = 0;
    visibleCount = batch;
    data = undefined;
    sets = [];
    duplicates.clear();
    repeat = false;
    list.replaceChildren();
    names.replaceChildren();
    edit(false);
    panel.hidden = true;
  }
  async function place(name:string) {
    const pages = chosen();
    if (!pages.length || saving) return;
    saving = true;
    render();
    try {
      await assign(pages,name);
      edit(false);
    } catch { notice.textContent = "未能保存任务，请重新选择标签页"; }
    finally {
      saving = false;
      await reload();
    }
  }
  more.onclick = ()=>expand();
  filter.onclick = ()=>{ repeat = !repeat; visibleCount = batch; updateSites(); };
  manage.onclick = ()=>{ edit(!editing); updateSites(); };
  input.oninput = buttons;
  clear.onclick = ()=>void place("");
  form.onsubmit = e=>{ e.preventDefault(); if (!save.disabled) void place(input.value.trim()); };

  function schedule() {
    if (refreshTimer || !open || !data || document.hidden) return;
    refreshTimer = window.setTimeout(()=>{
      refreshTimer = 0;
      void reload();
    },90);
  }
  function storage(changes:Record<string,chrome.storage.StorageChange>,area:string) {
    if (area==="local" && changes[tabKey]) {
      if (!(changes[tabKey].newValue as {enabled?:boolean} | undefined)?.enabled) reset();
      void reload();
    }
    else if (area==="session" && Object.keys(changes).some(key=>key.startsWith(taskPrefix))) schedule();
  }
  function changed(_id:number, info:chrome.tabs.OnUpdatedInfo) {
    if (info.url || info.title || info.groupId!=null || info.pinned!=null || info.discarded!=null || info.status) schedule();
  }
  function watchPages(on:boolean) {
    if (typeof chrome==="undefined" || !chrome.tabs?.onUpdated) return;
    if (!on) {
      window.clearTimeout(refreshTimer);
      refreshTimer = 0;
    }
    if (chrome.tabs.onUpdated.hasListener(changed) === on) return;
    const method = on ? "addListener" : "removeListener";
    chrome.tabs.onUpdated[method](changed);
    chrome.tabs.onRemoved[method](schedule);
    chrome.tabs.onReplaced[method](schedule);
    chrome.tabs.onAttached[method](schedule);
    chrome.tabs.onDetached[method](schedule);
    chrome.tabs.onMoved[method](schedule);
    chrome.tabGroups?.onUpdated?.[method](schedule);
  }
  function visible() {
    if (document.hidden) { revision++; watchPages(false); }
    else void reload();
  }
  function listen(on:boolean) {
    if (typeof chrome==="undefined" || !chrome.tabs?.onUpdated) return;
    const method = on ? "addListener" : "removeListener";
    chrome.storage.onChanged[method](storage);
    chrome.permissions.onRemoved[method](reload);
    if (on) document.addEventListener("visibilitychange",visible);
    else document.removeEventListener("visibilitychange",visible);
  }
  return {
    panel,
    get enabled() { return !!data; },
    get count() { return total; },
    get onlyTabs() { return repeat || editing; },
    revealAll() { expand(true); },
    search(text:string) {
      if (value!==text.trim()) visibleCount = batch;
      value = text.trim();
      render();
    },
    open() { open = true; listen(true); void reload(); },
    cancelEdit() {
      if (!editing) return false;
      if (!saving) { edit(false); updateSites(); manage.focus(); }
      return true;
    },
    close() { open = false; revision++; listen(false); reset(); },
  };
}
