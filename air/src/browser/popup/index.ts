// [INPUT] 当前标签、五个功能的本机开关与真实页面状态。
// [OUTPUT] 首次选择工具、页面动作与调速控件，权限只在独立设置页申请。
// [POS] 工具栏弹窗，不修改首页，不在弹窗里保管网页运行状态。
// [PROTOCOL] 原始标签和文档必须保持一致，识别失败保留刷新入口。
import { features, names, read, readAll, sitePattern, update, type FeatureID, type Settings } from "../core/settings";
import { runCommand, snapshot, type Snapshot } from "../core/dispatch";
import { syncPages } from "../core/sites";
import type { SpeedCommand } from "../core/shortcuts";
import { button, dismiss, el, icon, showError, text, toggle } from "../ui/controls";

const host = document.querySelector<HTMLElement>("#tools")!;
const nav = document.querySelector<HTMLElement>("nav")!;
const manage = button("选择工具", "edit");
const options = button("打开设置", "settings");
nav.append(manage, options);
const footer = document.querySelector("footer")!;
const trial = button("先试用", "try", "先试用");
const finish = button("完成选择", undefined, "完成");
const sites = button("设置本站自动运行", undefined, "本站自动运行");
sites.append(icon("next"));
footer.append(trial, finish, sites);
trial.onclick = () => {
  const url = chrome.runtime.getURL("trial.html");
  if (tab?.url === url) return window.close();
  trial.disabled = true;
  void chrome.tabs.create({url}).catch(showError).finally(() => { trial.disabled = false; });
};
sites.onclick = () => goSettings("sites");
finish.onclick = () => { editing = false; void refresh(); };
let config: Settings;
let tab: chrome.tabs.Tab | undefined;
let state: Snapshot | undefined;
let editing = false;
let busy = false;
let generation = 0;

function goSettings(section = "modules") {
  const url = new URL(chrome.runtime.getURL("options.html"));
  const site = sitePattern(tab?.url);
  if (site && section === "sites") url.searchParams.set("site", site);
  url.hash = section;
  void chrome.tabs.create({url:url.href}).catch(showError);
}
options.onclick = () => goSettings();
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

async function act(id:FeatureID, action:SpeedCommand | "toggle" = "toggle") {
  if (busy || !state || !tab?.id) return;
  busy = true;
  dismiss();
  try {
    await runCommand(tab.id, state, id, action);
    if (id !== "speed" && id !== "image-preview") window.close();
    else await refresh();
  } catch (e) { showError(e); }
  finally { busy = false; }
}

function tools() {
  host.setAttribute("aria-label", "网页工具");
  finish.hidden = sites.hidden = true;
  const available = features.filter(id => config[id].enabled);
  if (!available.length || editing) return selection();
  const media = available.includes("speed") || available.includes("pip");
  if (!state) {
    host.append(text("p",tab?.url === chrome.runtime.getURL("trial.html")
      ? "试用页上的按钮可以直接使用。"
      : "在普通网页上点 Air 使用工具，或先试用。", "hint"));
    return;
  }
  for (const id of available) {
    if (id === "speed") {
      if (!state.video) continue;
      const row = el("div",{className:"row speed",attrs:{"data-tool":id}});
      const controls = el("div",{className:"speed-controls"});
      const rate = +state.video.rate.toFixed(2);
      for (const [action, label] of [["decrease","降低 0.5 倍速"],["reset","恢复 1 倍速"],["increase","增加 0.5 倍速"]] as const) {
        const btn = action === "reset" ? button(label, undefined, rate + "×")
          : button(label, action === "decrease" ? "minus" : "plus");
        btn.dataset.action = action;
        btn.disabled = action === "increase" ? rate >= 4 : action === "decrease" && rate <= 0.25;
        btn.onclick = () => void act(id, action);
        controls.append(btn);
      }
      row.append(icon(id),text("span",names[id],"grow"),controls);
      host.append(row);
      continue;
    }
    if (id === "pip" && !state.video) continue;
    const on = id === "pip" ? !!state.video?.pip : state[id];
    const row = button((on ? "关闭" : "开启") + names[id],id);
    row.className = "row";
    row.dataset.tool = id;
    row.setAttribute("aria-pressed",String(on));
    row.append(text("span",names[id],"grow"),icon(on ? "check" : "next"));
    row.onclick = () => void act(id);
    host.append(row);
  }
  if (media && !state.video) {
    const retry = button("重新查找视频","refresh","未找到视频，重新检测");
    retry.className = "retry";
    retry.onclick = () => void refresh();
    host.append(retry);
  }
  if ((available.includes("speed") || available.includes("image-preview")) && sitePattern(tab?.url)) {
    sites.hidden = false;
  }
}

async function refresh() {
  const seq = ++generation;
  dismiss();
  try {
    const next = await readAll();
    if (seq !== generation) return;
    config = next;
    const any = features.some(id => config[id].enabled);
    const media = features.some(id => (id === "speed" || id === "pip") && config[id].enabled);
    const current = any && !editing && tab?.id && sitePattern(tab.url)
      ? await snapshot(tab.id, media).catch(() => undefined) : undefined;
    if (seq !== generation) return;
    state = current;
    const focus = document.activeElement?.getAttribute("aria-label");
    manage.hidden = !any || editing;
    finish.disabled = false;
    host.replaceChildren();
    tools();
    if (focus) Array.from(host.querySelectorAll<HTMLElement>("[aria-label]"))
      .find(node => node.getAttribute("aria-label") === focus)?.focus({preventScroll:true});
  } catch (e) { showError(e); }
}

void chrome.tabs.query({active:true,currentWindow:true}).then(([current]) => {
  tab = current;
  return refresh();
}).catch(showError);
