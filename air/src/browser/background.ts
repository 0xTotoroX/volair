// [INPUT] 用户授予的网站范围、独立功能偏好、工具栏请求及浏览器快捷键。
// [OUTPUT] 对已授权网站注册轻量监听，协调跨帧调速，按标签显示播放器实际倍速。
// [POS] Manifest V3 事件入口。网页状态留在各自文档，后台可以随时休眠。
// [PROTOCOL] 不查询历史或管理标签，不向未授权的网站发送工具脚本。
import { edgeKey, features, read, readAll, storageKey, type AutoID } from "./core/settings";
import { patterns, removeUnavailable } from "./core/sites";
import { actions, speedPresets } from "./core/shortcuts";
import { runCommand, snapshot } from "./core/dispatch";
import { showRateIcon } from "./ui/rate-icon";

const filenames = {edge:"edge.js", speed:"keys.js", "image-preview":"hover.js"};

type ScriptID = AutoID | "edge";
async function edgeScope() {
  const values = await readAll();
  if (!features.some(id=>values[id].enabled) || (await chrome.storage.local.get(edgeKey))[edgeKey] === false) return [];
  const {origins} = await chrome.permissions.getAll();
  return (origins ?? []).filter(pattern => /^https?:\/\//.test(pattern));
}

async function sync(id:ScriptID, reload:boolean) {
  const key = "air-" + id;
  const settings = id === "edge" ? undefined : await read(id);
  const matches = id === "edge" ? await edgeScope() : settings && features.includes(id) ? patterns(settings) : [];
  const excluded = settings?.excluded ?? [];
  const previous = (await chrome.scripting.getRegisteredContentScripts({ids:[key]}))[0];
  if (!matches.length) {
    if (previous) await chrome.scripting.unregisterContentScripts({ids:[key]});
    return;
  }
  const registration:chrome.scripting.RegisteredContentScript = {
    id:key, matches, excludeMatches:excluded, js:[filenames[id]],
    runAt:"document_start", allFrames:id === "speed", persistAcrossSessions:true,
  };
  if (previous) {
    const unchanged = same(previous.matches, matches) && same(previous.excludeMatches, excluded)
      && previous.js?.[0] === filenames[id];
    if (unchanged && !reload) return;
    if (!unchanged) await chrome.scripting.updateContentScripts([registration]);
  } else {
    await chrome.scripting.registerContentScripts([registration]);
  }
  // 注册只覆盖后续导航。现有文档内的脚本按同一配置自行清理、避免重复监听。
  const tabs = await chrome.tabs.query({url:matches});
  await Promise.allSettled(tabs.flatMap(tab => tab.id == null ? [] : [
    chrome.scripting.executeScript({target:{tabId:tab.id,allFrames:id === "speed"}, files:[filenames[id]]}),
  ]));
}

function same(a?:string[], b?:string[]) {
  return [...(a ?? [])].sort().join("\n") === [...(b ?? [])].sort().join("\n");
}

let pending = Promise.resolve(true);
function reconcile(reload = false) {
  pending = pending.then(async () => {
    await removeUnavailable();
    const results = await Promise.allSettled((Object.keys(filenames) as ScriptID[]).map(id => sync(id,reload)));
    return results.every(item => item.status === "fulfilled");
  }).catch(() => false);
  return pending;
}
chrome.runtime.onInstalled.addListener(() => { void reconcile(true); });
chrome.runtime.onStartup.addListener(() => { void reconcile(); });
chrome.permissions.onAdded.addListener(() => { void reconcile(); });
chrome.permissions.onRemoved.addListener(() => { void reconcile(); });
chrome.storage.local.onChanged.addListener(changes => {
  if (changes[edgeKey] || features.some(id => changes[storageKey(id)])) void reconcile();
});
// 每个标签只保留正在进行的回读。导航、关闭或更新一轮后，迟到的读数直接作废。
const checking = new Map<number,symbol>();
chrome.tabs.onRemoved.addListener(id => { checking.delete(id); });
chrome.tabs.onUpdated.addListener((id,info) => {
  if (info.status === "loading") checking.delete(id);
});
async function refreshIcon(tabId:number) {
  const ticket = Symbol();
  checking.set(tabId,ticket);
  try {
    const state = await snapshot(tabId,true,undefined,true).catch(() => undefined);
    if (checking.get(tabId) !== ticket) return;
    await showRateIcon(tabId,state?.video?.rate);
    if (state && checking.get(tabId) === ticket) {
      void chrome.runtime.sendMessage({type:"air.videoState",tabId,state}).catch(() => {});
    }
  } finally {
    if (checking.get(tabId) === ticket) checking.delete(tabId);
  }
}

chrome.runtime.onMessage.addListener((msg, sender, respond) => {
  if (sender.id !== chrome.runtime.id) return;
  if (msg?.type === "air.sync" && sender.url?.startsWith(chrome.runtime.getURL(""))) {
    void reconcile().then(respond);
    return true;
  }
  const id = sender.tab?.id;
  if (!sender.documentId || id == null) return;
  if (msg?.type === "air.edge" && sender.frameId === 0 && sender.tab?.active) {
    const {tool,action} = msg;
    const inspect = tool === "inspect";
    if (!inspect && !features.includes(tool)) return;
    if (tool === "speed" && !actions.includes(action) && !speedPresets.includes(action)) return;
    void snapshot(id,inspect || tool === "speed" || tool === "pip").then(async state => {
      if (state.documentId !== sender.documentId) throw Error("网页已切换");
      if (inspect) return {video:state.video};
      const rate = await runCommand(id,state,tool,tool === "speed" ? action : "toggle");
      return {rate};
    }).then(respond,error => respond({error:error.message || "操作失败"}));
    return true;
  }
  if (!features.includes("speed")) return;
  if (msg?.type === "air.videoChanged") {
    void refreshIcon(id).catch(() => {});
    return;
  }
  if (!sender.tab?.active || msg?.type !== "air.frameSpeed" || !actions.includes(msg.command)) return;
  void snapshot(id, true, sender.documentId).then(state => {
    if (state.video && state.video.documentId !== sender.documentId) {
      return runCommand(id, state, "speed", msg.command, true);
    }
  }).catch(() => {});
});
chrome.commands.onCommand.addListener((command, tab) => {
  if (tab?.id == null || !tab.active || !features.some(id => id === command)) return;
  if (command === "reader" || command === "outline" || command === "pip" || command === "image-preview") {
    const id = tab.id;
    void read(command).then(async value => {
      if (value.enabled) await runCommand(id, await snapshot(id, command === "pip"), command);
    }).catch(() => {});
  }
});
