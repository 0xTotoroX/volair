// [INPUT] 选项页的明确操作、可选权限和本机配置。
// [OUTPUT] 搜索、同站分组和休眠的有效开关。缺权限即停用。
// [POS] 首页、选项页和后台共享。不扩大网页授权。
// [PROTOCOL] 先取得权限，再保存并核对；不使用浏览历史。
export const tabKey = "air.tabs.v1";
export const taskPrefix = "air.task.";
export const cursorKey = "air.tabs.cursor";
export const access:chrome.permissions.Permissions = {permissions:["tabs","tabGroups","alarms"]};
export type Preferences = {enabled:boolean; group:boolean; idle:boolean};

export async function preferences():Promise<Preferences> {
  const raw = (await chrome.storage.local.get(tabKey))[tabKey] as Partial<Preferences> | undefined;
  const enabled = raw?.enabled === true && await chrome.permissions.contains(access);
  return {enabled,group:enabled && raw?.group===true,idle:enabled && raw?.idle === true && await hasSites()};
}

async function hasSites() {
  const origins = (await chrome.permissions.getAll()).origins ?? [];
  return origins.some(origin=>/^https?:\/\//.test(origin));
}

export async function setPreference(key:keyof Preferences, on:boolean) {
  if (key === "enabled" && on && !await chrome.permissions.request(access)) {
    throw Error("未获得标签页权限，设置未更改");
  }
  await navigator.locks.request(tabKey,async()=>{
    const state = await preferences();
    if (key !== "enabled" && !state.enabled) throw Error("请先启用标签页管理");
    if (key === "idle" && on && !await hasSites()) throw Error("请先在「网站权限」中授权要检查的网站");
    const next = key === "enabled" ? {enabled:on,group:on && state.group,idle:on && state.idle} : {...state,[key]:on};
    await chrome.storage.local.set({[tabKey]:next});
    const saved = await preferences();
    if (saved.enabled !== next.enabled || saved.group !== next.group || saved.idle !== next.idle) throw Error("设置已变化，请重新确认");
    if (!await chrome.runtime.sendMessage({type:"air.tabs.sync"}).catch(()=>false)) {
      await chrome.storage.local.set({[tabKey]:state});
      throw Error("标签页设置未能生效，请重新开启");
    }
  });
}

export async function clearTasks() {
  const keys = (await chrome.storage.session.getKeys()).filter(k=>k.startsWith(taskPrefix) || k === cursorKey);
  if (keys.length) await chrome.storage.session.remove(keys);
}
