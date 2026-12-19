// [INPUT] 用户授予的网站范围、独立功能偏好、工具栏请求及浏览器快捷键。
// [OUTPUT] 对已授权网站注册轻量监听，复查打开的页面并协调跨帧调速。
// [POS] Manifest V3 事件入口。网页状态留在各自文档，后台可以随时休眠。
// [PROTOCOL] 不查询历史或管理标签，不向未授权的网站发送工具脚本。
import { automatic, features, read, storageKey, type AutoID } from "./core/settings";
import { patterns, removeUnavailable } from "./core/sites";
import { actions } from "./core/shortcuts";
import { runCommand, snapshot } from "./core/dispatch";

const filenames = {speed:"keys.js", "image-preview":"hover.js"};

async function sync(id:AutoID) {
  const key = "air-" + id;
  const settings = await read(id);
  const matches = automatic.includes(id) ? patterns(settings) : [];
  const previous = (await chrome.scripting.getRegisteredContentScripts({ids:[key]}))[0];
  if (!matches.length) {
    if (previous) await chrome.scripting.unregisterContentScripts({ids:[key]});
    return;
  }
  const registration:chrome.scripting.RegisteredContentScript = {
    id:key, matches, excludeMatches:settings.excluded, js:[filenames[id]],
    runAt:"document_start", allFrames:id === "speed", persistAcrossSessions:true,
  };
  if (previous) {
    if (same(previous.matches, matches) && same(previous.excludeMatches, settings.excluded)
        && previous.js?.[0] === filenames[id]) return;
    await chrome.scripting.updateContentScripts([registration]);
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
function reconcile() {
  pending = pending.then(async () => {
    await removeUnavailable();
    const results = await Promise.allSettled((Object.keys(filenames) as AutoID[]).map(sync));
    return results.every(item => item.status === "fulfilled");
  }).catch(() => false);
  return pending;
}
chrome.runtime.onInstalled.addListener(() => { void reconcile(); });
chrome.runtime.onStartup.addListener(() => { void reconcile(); });
chrome.permissions.onRemoved.addListener(() => { void reconcile(); });
chrome.storage.local.onChanged.addListener(changes => {
  if (automatic.some(id => changes[storageKey(id)])) void reconcile();
});
chrome.runtime.onMessage.addListener((msg, sender, respond) => {
  if (sender.id !== chrome.runtime.id) return;
  if (msg?.type === "air.sync" && sender.url?.startsWith(chrome.runtime.getURL(""))) {
    void reconcile().then(respond);
    return true;
  }
  const id = sender.tab?.id;
  if (!features.includes("speed") || !sender.documentId || !sender.tab?.active || id == null || msg?.type !== "air.frameSpeed" || !actions.includes(msg.command)) return;
  void snapshot(id, true, sender.documentId).then(state => {
    if (state.video && state.video.documentId !== sender.documentId) {
      return runCommand(id, state, "speed", msg.command, true);
    }
  }).catch(() => {});
});
chrome.commands.onCommand.addListener((command, tab) => {
  if (tab?.id == null || !tab.active || !features.some(id => id === command)) return;
  if (command === "reader" || command === "outline" || command === "pip") {
    const id = tab.id;
    void read(command).then(async value => {
      if (value.enabled) await runCommand(id, await snapshot(id, command === "pip"), command);
    }).catch(() => {});
  }
});
