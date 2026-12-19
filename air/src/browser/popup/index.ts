// [INPUT] 当前标签、五个功能的本机开关与真实页面状态。
// [OUTPUT] 首次选择工具、页面动作与调速控件，权限只在独立设置页申请。
// [POS] 工具栏弹窗，不修改首页，不在弹窗里保管网页运行状态。
// [PROTOCOL] 原始标签和文档必须保持一致，识别失败保留刷新入口。
import { features, names, read, readAll, sitePattern, update, type FeatureID, type Settings } from "../core/settings";
import { runCommand, snapshot, type Snapshot } from "../core/dispatch";
import { syncPages } from "../core/sites";
import { speedCommand, speedPresets } from "../core/shortcuts";
import type { Command } from "../core/page";
import { button, dismiss, el, icon, showError, text, toggle } from "../ui/controls";

const host = document.querySelector<HTMLElement>("#tools")!;
const nav = document.querySelector<HTMLElement>("nav")!;
const manage = button("选择工具", "edit");
const options = button("打开设置", "settings");
nav.append(manage, options);
const footer = document.querySelector("footer")!;
const finish = button("完成选择", undefined, "完成");
footer.append(finish);
finish.onclick = () => { editing = false; void refresh(); };
let config: Settings;
let tab: chrome.tabs.Tab | undefined;
let pageReady: Promise<Snapshot> | undefined;
let mediaTarget: Snapshot | undefined;
let editing = false;
let busy = false;
let generation = 0;

options.onclick = () => {
  const url = new URL(chrome.runtime.getURL("options.html"));
  const site = sitePattern(tab?.url);
  if (site) url.searchParams.set("site", site);
  url.hash = "modules";
  void chrome.tabs.create({url:url.href}).catch(showError);
};
manage.onclick = () => {
  if (busy) return;
  editing = !editing;
  void refresh();
};

function selection() {
  host.setAttribute("aria-label", "选择网页工具");
  finish.hidden = !features.some(id => config[id].enabled);
  for (const id of features) {
    const control = toggle(names[id],config[id].enabled);
    const row = el("label",{className:"row", attrs:{"data-tool":id}});
    row.append(icon(id),text("span",names[id],"grow"),control);
    host.append(row);
    control.onchange = async () => {
      const enabled = control.checked;
      control.disabled = finish.disabled = manage.disabled = true;
      dismiss();
      try {
        const saved = await update(id, current => { current.enabled = enabled; });
        if (id === "speed" || id === "image-preview") await syncPages();
        control.checked = saved.enabled;
      } catch (e) {
        control.checked = await read(id).then(value => value.enabled).catch(() => !enabled);
        showError(e);
      }
      finally {
        control.disabled = false;
        manage.disabled = !!host.querySelector("input:disabled");
        finish.hidden = !host.querySelector("input:checked");
        finish.disabled = manage.disabled;
      }
    };
  }
}

type ViewID = "reader" | "outline" | "image-preview";

async function act(id:FeatureID, action:Command = "toggle") {
  if (busy || !tab?.id || !pageReady) return;
  busy = true;
  dismiss();
  try {
    const target = id === "speed" || id === "pip" ? mediaTarget : await pageReady;
    if (!target) throw Error("未找到可用的视频");
    const actual = await runCommand(tab.id, target, id, action);
    if (id === "speed") {
      if (typeof actual === "number" && target === mediaTarget && target.video) {
        target.video.rate = actual;
        showRate(actual);
      } else void detectVideo(generation);
    } else if (id === "image-preview") void updateViews(generation, target.documentId);
    else window.close();
  } catch (e) { showError(e); }
  finally { busy = false; }
}

window.addEventListener("keydown", event => {
  if (!config?.speed?.enabled || !mediaTarget?.video || !event.isTrusted) return;
  const action = speedCommand(config.speed.keys, event);
  if (!action) return;
  event.preventDefault();
  if (!event.repeat) void act("speed", action);
});

function showRate(current:number) {
  const row = host.querySelector<HTMLElement>('[data-tool="speed"]');
  if (!row) return;
  const rate = +current.toFixed(2);
  for (const btn of row.querySelectorAll("button")) {
    const action = btn.dataset.action;
    if (action === "reset") {
      btn.textContent = rate + "×";
      btn.setAttribute("aria-label", "当前 " + rate + " 倍，恢复 1 倍速");
    } else if (action === "increase") btn.disabled = current >= 4;
    else if (action === "decrease") btn.disabled = current <= 0.25;
    else btn.setAttribute("aria-pressed",String(Number(action) === current));
  }
}

function renderSpeed() {
  const group = el("div",{className:"speed-group",attrs:{"data-tool":"speed"}});
  const row = el("div",{className:"row speed"});
  const controls = el("div",{className:"speed-controls"});
  for (const [action, label] of [["decrease","降低 0.5 倍速"],["reset","恢复 1 倍速"],["increase","增加 0.5 倍速"]] as const) {
    const btn = action === "reset" ? button(label)
      : button(label, action === "decrease" ? "minus" : "plus");
    btn.dataset.action = action;
    btn.onclick = () => void act("speed", action);
    controls.append(btn);
  }
  row.append(icon("speed"),text("span",names.speed,"grow"),controls);
  const presets = el("div",{className:"rates",attrs:{role:"group","aria-label":"常用倍速"}});
  for (const rate of speedPresets) {
    const btn = button("切换到 " + rate + " 倍速", undefined, String(rate));
    btn.dataset.action = String(rate);
    btn.onclick = () => void act("speed", rate);
    presets.append(btn);
  }
  group.append(row,presets);
  return group;
}

function viewButton(id:ViewID | "pip", active?:boolean) {
  const row = button(names[id],id);
  row.className = "row";
  row.dataset.tool = id;
  row.append(text("span",names[id],"grow"),text("span","","shortcut"));
  void shortcuts.then(keys => {
    const key = keys.find(key => key.name === id)?.shortcut;
    if (key) row.querySelector(".shortcut")!.textContent = key;
  });
  row.onclick = () => void act(id);
  if (active !== undefined) mark(row,id,active);
  return row;
}

function mark(row:HTMLElement, id:FeatureID, on:boolean) {
  row.title = (on ? "关闭" : "开启") + names[id];
  row.setAttribute("aria-label",row.title);
  row.setAttribute("aria-pressed",String(on));
  row.firstElementChild?.replaceWith(icon(on ? "check" : id));
}

function inaccessible() {
  host.replaceChildren(text("p", "请在普通网页上使用 Air。", "hint"));
}

async function updateViews(seq:number, documentId?:string) {
  if (!tab?.id) return;
  const ready = snapshot(tab.id,false).then(current => {
    if (documentId && current.documentId !== documentId) throw Error("网页已切换，请重新打开 Air");
    return current;
  });
  pageReady = ready;
  try {
    const current = await ready;
    if (seq !== generation || pageReady !== ready) return;
    for (const id of ["reader","outline","image-preview"] as const) {
      const row = host.querySelector<HTMLElement>('[data-tool="'+id+'"]');
      if (row) mark(row,id,current[id]);
    }
  } catch {
    if (seq === generation && pageReady === ready) inaccessible();
  }
}

// 只更新末尾的视频区域。慢子帧不能阻止阅读、大纲、图片、设置或开关。
async function detectVideo(seq:number) {
  const box = host.querySelector<HTMLElement>("#media");
  if (!box || !tab?.id || !pageReady) return;
  const id = tab.id;
  mediaTarget = undefined;
  for (const btn of box.querySelectorAll("button")) btn.disabled = true;
  const retry = (title:string) => {
    const btn = button("重新查找视频","refresh",title);
    btn.className = "retry";
    btn.onclick = () => { if (!busy) void refresh(); };
    box.replaceChildren(btn);
  };
  const limit = window.setTimeout(() => {
    if (seq === generation && box.isConnected) retry("视频检测较慢，重新检测");
  },1800);
  try {
    const current = await pageReady;
    if (seq !== generation || !box.isConnected) return;
    const next = await snapshot(id,true);
    if (seq !== generation || !box.isConnected) return;
    if (next.documentId !== current.documentId) return retry("网页已切换，重新检测");
    mediaTarget = next;
    if (!next.video) {
      if (host.childElementCount === 1) return retry("未找到视频，重新检测");
      box.replaceChildren();
      return;
    }
    const focus = box.contains(document.activeElement) ? document.activeElement?.getAttribute("data-action") : null;
    box.replaceChildren();
    if (config.speed?.enabled) {
      box.append(renderSpeed());
      showRate(next.video.rate);
    }
    if (config.pip?.enabled) box.append(viewButton("pip",next.video.pip));
    if (focus) box.querySelector<HTMLElement>('[data-action="'+focus+'"]')?.focus({preventScroll:true});
  } catch {
    if (seq === generation && box.isConnected) retry("无法读取视频，重新检测");
  } finally { clearTimeout(limit); }
}

// 站点菜单和遥控器也可能改变速度。只接受后台对当前页面的实际回读。
chrome.runtime.onMessage.addListener((msg,sender) => {
  if (sender.id !== chrome.runtime.id || sender.tab || msg?.type !== "air.videoState" ||
      !tab?.id || msg.tabId !== tab.id || !config?.speed?.enabled || !mediaTarget || busy) return;
  const state:Snapshot = msg.state;
  if (state.documentId !== mediaTarget.documentId) return;
  if (state.video && state.video.documentId === mediaTarget.video?.documentId) {
    mediaTarget = state;
    showRate(state.video.rate);
  } else if (state.video || mediaTarget.video) void detectVideo(generation);
});

const shortcuts = chrome.commands.getAll().catch(() => []);
const activeTab = chrome.tabs.query({active:true,currentWindow:true}).then(([current])=>current);

async function refresh() {
  const seq = ++generation;
  dismiss();
  try {
    const [next,current] = await Promise.all([readAll(),activeTab]);
    if (seq !== generation) return;
    config = next;
    tab = current;
    pageReady = undefined;
    mediaTarget = undefined;
    const available = features.filter(id => config[id].enabled);
    manage.hidden = !available.length || editing;
    finish.disabled = false;
    finish.hidden = true;
    host.replaceChildren();
    if (!available.length || editing) return selection();
    host.setAttribute("aria-label","网页工具");
    if (!tab?.id || !sitePattern(tab.url)) return inaccessible();
    for (const id of available) {
      if (id !== "speed" && id !== "pip") host.append(viewButton(id));
    }
    const media = available.includes("speed") || available.includes("pip");
    if (media) {
      const box = el("div",{id:"media"});
      if (!host.childElementCount) box.append(text("p","正在查找视频…","detect"));
      host.append(box);
    }
    void updateViews(seq);
    if (media) void detectVideo(seq);
  } catch (e) { showError(e); }
}

void refresh();
