// [INPUT] 可选的 30 分钟休眠、浏览器标签状态及已获许可的只读页面。
// [OUTPUT] 有界检查并请求浏览器释放闲置内容。保留标签和导航记录。
// [POS] 仅由事件后台调用。没有逐页常驻监听。
// [PROTOCOL] 信息不全、授权不足、导航或页面有交互风险时一律跳过。
import { sitePattern } from "../core/settings";
import { cursorKey, preferences, taskPrefix } from "./preferences";

export const limit = 30*60_000;
export const idleAlarm = "air.tabs.idle";
export function eligible(tab:chrome.tabs.Tab, now:number) {
  return tab.id != null && !tab.incognito && !tab.active && !tab.pinned && tab.groupId === -1
    && tab.status === "complete" && !tab.pendingUrl && tab.audible === false && !tab.discarded
    && tab.autoDiscardable === true && tab.lastAccessed > 0 && now-tab.lastAccessed >= limit
    && !!sitePattern(tab.url);
}

// 此方法由 scripting 序列化到隔离环境，只返回布尔值。避免触碰表单值及用户输入。
export function safeToSleep(href:string, age:number, lastActive:number) {
  // lastAccessed 是上次切入的时刻，不能把前台阅读的时间算进闲置时长。
  const states = performance.getEntriesByType("visibility-state");
  const last = states.at(-1);
  if (last?.name !== "hidden" || !Number.isFinite(last.startTime)
      || performance.timeOrigin+last.startTime < lastActive || performance.now()-last.startTime < age) return false;
  if (location.href !== href || document.visibilityState !== "hidden" || document.hasFocus()
      || document.readyState !== "complete" || document.designMode === "on"
      || document.pictureInPictureElement || document.fullscreenElement
      || (window as Window & {documentPictureInPicture?:{window?:Window}}).documentPictureInPicture?.window
      || window.frames.length || !document.body || !document.getSelection()?.isCollapsed) return false;
  // 限定为无交互状态的阅读页。多帧、编辑器、播放器、嵌入程序及复杂自定义组件交给浏览器自行管理。
  if (!document.querySelector("article,main,[role=main]") ||
      document.querySelector("iframe,frame,embed,object,video,audio,canvas,dialog[open],input:not([type=hidden]),textarea,select,"+
        "[contenteditable],[role=textbox],[role=application],[role=combobox],[data-air-reader],[data-air-outline],[data-air-panel]")) return false;
  const nodes = document.getElementsByTagName("*");
  if (nodes.length > 6000) return false;
  for (const el of nodes) {
    if (el.shadowRoot || el.localName.includes("-")) return false;
  }
  return true;
}

async function inspect(tab:chrome.tabs.Tab) {
  const origin = sitePattern(tab.url);
  if (!origin || !await chrome.permissions.contains({origins:[origin]})) return false;
  let timer:ReturnType<typeof setTimeout> | undefined;
  try {
    const script = chrome.scripting.executeScript({
      target:{tabId:tab.id!},injectImmediately:true,func:safeToSleep,
      args:[tab.url!,limit,tab.lastAccessed] as [string,number,number],
    }).then(frames=>frames.length===1 && frames[0].frameId===0 && frames[0].result===true);
    return await Promise.race([script,new Promise<boolean>(done=>{ timer=setTimeout(()=>done(false),800); })]);
  } finally { clearTimeout(timer); }
}

export async function sleepIdle() {
  if (!(await preferences()).idle) return;
  const now = Date.now();
  const pages = (await chrome.tabs.query({windowType:"normal",active:false})).filter(t=>eligible(t,now));
  if (!pages.length) return;
  // MV3 后台会在两次唤醒之间退出。只记上批最后一个标签编号，避免始终检查前八页。
  const tasks = await chrome.storage.session.get([cursorKey,...pages.map(t=>taskPrefix+t.id)]);
  const offset = pages.findIndex(t=>t.id === tasks[cursorKey]) + 1;
  const batch = [...pages.slice(offset),...pages.slice(0,offset)].filter(t=>!tasks[taskPrefix+t.id]).slice(0,8);
  if (!batch.length) return;
  if (pages.length > 8) await chrome.storage.session.set({[cursorKey]:batch.at(-1)!.id});
  for (const t of batch) {
    try {
      const id = t.id!;
      if (!(await preferences()).idle) return;
      if (!await inspect(t)) continue;
      const [fresh,config,labels] = await Promise.all([
        chrome.tabs.get(id),preferences(),chrome.storage.session.get(taskPrefix+id),
      ]);
      if (!config.idle) return;
      if (labels[taskPrefix+id] || !eligible(fresh,Date.now()) || t.url!==fresh.url
          || t.lastAccessed!==fresh.lastAccessed || t.windowId!==fresh.windowId) continue;
      await chrome.tabs.discard(id);
    } catch { /* 正在关闭、切换或不可访问的标签不处理。 */ }
  }
}
