// [INPUT] 网站授权与每个功能自己选择的自动运行范围。
// [OUTPUT] 启用、撤销及匹配规则。访问一个网站不会同时启用另一个工具。
// [POS] 只有扩展页面的用户手势可以发起授权。未授权时手动按钮仍可用。
// [PROTOCOL] 权限变更须核对已经打开的页和重新打开的页。
import { allSites, automatic, read, update, type AutoID, type Settings } from "./settings";

export function everywhere(settings: Settings[AutoID]) {
  return allSites.every(origin => settings.sites.includes(origin));
}

export function patterns(settings:Settings[AutoID]): string[] {
  return settings.enabled ? settings.sites : [];
}

export async function syncPages(): Promise<void> {
  const ok = await chrome.runtime.sendMessage({type:"air.sync"});
  if (!ok) throw Error("自动运行设置未生效，请重试");
}

export async function setScope(id:AutoID, enable:boolean, pattern?:string) {
  // 只在独立设置页从当前用户操作发起授权，普通网页上的面板不申请权限。先获授权再写开关。
  if (enable && !await chrome.permissions.request({origins: pattern ? [pattern] : allSites})) {
    throw Error("未获得网站权限，设置未更改");
  }
  const next = await update(id, value => {
    if (enable && !value.enabled) throw Error("工具已停用，请先在功能模块中开启");
    if (!pattern) {
      value.sites = enable ? [...allSites] : [];
      value.excluded = [];
    } else if (everywhere(value)) {
      value.excluded = value.excluded.filter(site => site !== pattern);
      if (!enable) value.excluded.push(pattern);
    } else {
      value.sites = value.sites.filter(site => site !== pattern);
      if (enable) value.sites.push(pattern);
    }
  });
  await syncPages();
  return next;
}

export async function revoke(pattern:string) {
  // “移除权限”是浏览器级操作，此处同步更新所有用到它的模块。
  const scopes = allSites.includes(pattern) ? allSites : [pattern];
  if (!await chrome.permissions.remove({origins:scopes})) throw Error("未能移除网站权限");
  await syncPages();
}

export async function removeUnavailable() {
  for (const id of automatic) {
    const settings = await read(id);
    const lost = new Set<string>();
    for (const pattern of settings.sites) {
      if (!await chrome.permissions.contains({origins:[pattern]})) lost.add(pattern);
    }
    if (lost.size) await update(id, current => {
      current.sites = current.sites.filter(site => !lost.has(site));
      if (!everywhere(current)) current.excluded = [];
    });
  }
}
