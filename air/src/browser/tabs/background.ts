// [INPUT] 可选标签权限、设置变化、浏览器启动及定时唤醒。
// [OUTPUT] 按需启用同站归组，维护休眠时钟，标签离开时释放临时任务。
// [POS] 浏览器后台唯一装配点，按设置对账。
// [PROTOCOL] 停用后清除临时状态，不删除原生标签页和分组。
import { excludedPrefix, registerGrouping, retryGrouping } from "./grouping";
import { retryAlarm } from "./saved-groups";
import { idleAlarm, sleepIdle } from "./idle";
import { access, clearTasks, cursorKey, preferences, tabKey, taskPrefix } from "./preferences";

let checking = false;
function alarm(item:chrome.alarms.Alarm) {
  if (item.name===retryAlarm) { retryGrouping(); return; }
  if (item.name!==idleAlarm || checking) return;
  checking = true;
  void sleepIdle().catch(()=>{}).finally(()=>{ checking=false; });
}

function listen() {
  if (chrome.alarms && !chrome.alarms.onAlarm.hasListener(alarm)) chrome.alarms.onAlarm.addListener(alarm);
}
async function reconcile() {
  listen();
  const config = await preferences();
  if (!config.enabled) await clearTasks();
  else if (!config.idle) await chrome.storage.session.remove(cursorKey);
  if (!chrome.alarms) return !config.idle;
  const existing = await chrome.alarms.get(idleAlarm);
  if (config.idle && !existing) await chrome.alarms.create(idleAlarm,{periodInMinutes:5});
  if (!config.idle && existing) await chrome.alarms.clear(idleAlarm);
  return !!await chrome.alarms.get(idleAlarm) === config.idle;
}

let pending = Promise.resolve(true);
function sync() {
  pending = pending.then(reconcile).catch(()=>false);
  return pending;
}
export function registerTabs() {
  registerGrouping();
  listen();
  chrome.runtime.onInstalled.addListener(()=>{ void sync(); });
  chrome.runtime.onStartup.addListener(()=>{ void sync(); });
  chrome.storage.local.onChanged.addListener(changes=>{ if (changes[tabKey]) void sync(); });
  chrome.permissions.onAdded.addListener(added=>{
    if (added.permissions?.includes("alarms")) void sync();
  });
  chrome.permissions.onRemoved.addListener(removed=>{
    if (removed.permissions?.some(p=>access.permissions!.includes(p))) {
      void chrome.storage.local.remove(tabKey).then(sync);
    } else if (removed.origins?.length) {
      void navigator.locks.request(tabKey,async()=>{
        const config = await preferences();
        const raw = (await chrome.storage.local.get(tabKey))[tabKey] as {idle?:boolean} | undefined;
        if (config.enabled && !config.idle && raw?.idle) await chrome.storage.local.set({[tabKey]:config});
        await sync();
      });
    }
  });
  chrome.runtime.onMessage.addListener((msg,sender,respond)=>{
    if (msg?.type!=="air.tabs.sync" || sender.id!==chrome.runtime.id
        || !sender.url?.startsWith(chrome.runtime.getURL("options.html"))) return;
    void sync().then(respond);
    return true;
  });
  function release(id:number) { void chrome.storage.session.remove(taskPrefix+id); }
  chrome.tabs.onRemoved.addListener(id=>{ void chrome.storage.session.remove([taskPrefix+id,excludedPrefix+id]); });
  chrome.tabs.onDetached.addListener(release);
  // 部分浏览器休眠时替换底层标签编号，窗口和标签栏位置不变。
  chrome.tabs.onReplaced.addListener((added,removed)=>{
    void navigator.locks.request(tabKey,async()=>{
      const from = taskPrefix+removed, to = taskPrefix+added;
      const old = await chrome.storage.session.get([from,to]);
      if (!old[from]) return;
      const tab = await chrome.tabs.get(added).catch(()=>undefined);
      if (tab && !tab.incognito && !old[to] && (await preferences()).enabled) {
        await chrome.storage.session.set({[to]:old[from]});
      }
      await chrome.storage.session.remove(from);
    });
  });
}
