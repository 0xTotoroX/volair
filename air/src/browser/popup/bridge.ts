// [INPUT] 工具栏激活动作和 Air 自己的面板请求。
// [OUTPUT] 在触发操作的文档打开面板，转交网页动作或持久化设置。
// [POS] 仅由扩展后台加载。所有网站权限仍在独立设置页申请。
// [PROTOCOL] 从发送方获取标签和文档，忽略其他框架。绝不接受页面指定的脚本或网址。
import { runCommand, snapshot, type Snapshot } from "../core/dispatch";
import { features, sitePattern, update, type FeatureID } from "../core/settings";
import { actions, speedPresets, type SpeedCommand } from "../core/shortcuts";

export type PanelRequest =
  | {kind:"settings"}
  | {kind:"zoom"}
  | {kind:"enable"; id:FeatureID; enabled:boolean}
  | {kind:"media"}
  | {kind:"run"; id:Exclude<FeatureID,"speed"|"pip">}
  | {kind:"run"; id:"pip"; frame:string}
  | {kind:"run"; id:"speed"; frame:string; action:SpeedCommand|number};

export type PanelResult = {error?:string; video?:Snapshot["video"]; rate?:number; enabled?:boolean; zoom?:number};

async function open(tab:chrome.tabs.Tab) {
  if (tab.id == null || !tab.active) return;
  const tabId = tab.id;
  try {
    if (sitePattern(tab.url)) {
      await chrome.scripting.executeScript({target:{tabId},files:["popup.js"],injectImmediately:true});
      return;
    }
    // Air 自己的首页与设置页不允许 scripting 注入，按标签唤起随页提供的面板。
    if (await chrome.runtime.sendMessage({type:"air.ownPanel",tabId})) return;
  } catch { /* 浏览器内部页面或商店页面可能拒绝注入。 */ }
  const current = await chrome.tabs.get(tabId).catch(() => undefined);
  if (current?.active && current.url === tab.url) await chrome.runtime.openOptionsPage();
}

async function handle(request:PanelRequest, sender:chrome.runtime.MessageSender,
                      reconcile:()=>Promise<boolean>):Promise<PanelResult> {
  const tabId = sender.tab?.id;
  const own = sender.url?.startsWith(chrome.runtime.getURL(""));
  const stale = "网页已切换，请重新打开 Air";
  if (sender.frameId !== 0 || !sender.documentId || !sender.tab?.active || tabId == null) throw Error(stale);
  if (request.kind === "zoom") return {zoom:await chrome.tabs.getZoom(tabId)};
  if (request.kind === "settings") {
    const site = sitePattern(sender.url);
    if (!site) await chrome.runtime.openOptionsPage();
    else {
      const url = new URL(chrome.runtime.getURL("options.html"));
      url.searchParams.set("site",site);
      url.hash = "modules";
      await chrome.tabs.create({url:url.href,windowId:sender.tab.windowId});
    }
    return {};
  }
  if (request.kind === "enable" && features.includes(request.id) && typeof request.enabled === "boolean") {
    const saved = await update(request.id,value => { value.enabled = request.enabled; });
    if ((request.id === "speed" || request.id === "image-preview") && !await reconcile()) {
      throw Error("自动运行设置未生效，请重试");
    }
    return {enabled:saved.enabled};
  }
  if (own || !sitePattern(sender.url)) throw Error(stale);
  if (request.kind !== "media" && (request.kind !== "run" || !features.includes(request.id))) throw Error(stale);
  const media = request.kind === "media" || request.id === "speed" || request.id === "pip";
  const state = await snapshot(tabId,media);
  if (state.documentId !== sender.documentId || !state.panel) throw Error(stale);
  if (request.kind === "media") return {video:state.video};
  if (request.id === "pip" || request.id === "speed") {
    if (!state.video || state.video.documentId !== request.frame) throw Error("视频已切换，请重新打开 Air");
  }
  if (request.id === "speed") {
    const action = request.action;
    if (!(typeof action === "number" ? speedPresets.includes(action) : actions.includes(action))) {
      throw Error("无效的倍速");
    }
    const rate = await runCommand(tabId,state,"speed",action);
    return {rate:rate ?? undefined};
  }
  await runCommand(tabId,state,request.id);
  return {};
}

export function registerPanel(reconcile:()=>Promise<boolean>) {
  chrome.action.onClicked.addListener(tab => { void open(tab).catch(() => {}); });
  chrome.runtime.onMessage.addListener((msg,sender,respond) => {
    if (sender.id !== chrome.runtime.id || msg?.type !== "air.panel" || !msg.request) return;
    void handle(msg.request,sender,reconcile).then(respond,error => respond({error:error.message || "操作失败"}));
    return true;
  });
}
