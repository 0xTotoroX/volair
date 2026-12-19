// [INPUT] 已授权文档的隔离环境、网页功能入口与独立开关。
// [OUTPUT] 每个文档一份可取消的运行状态。重复注入只替换入口，不重复绑定。
// [POS] 页内接口。弹窗和后台只接收可序列化的状态，不接收正文或图片。
// [PROTOCOL] 新功能检查中断、页面切换与跨标签停用。
import { applies, parse, read, sitePattern, storageKey, type AutoID, type FeatureID, type Settings } from "./settings";
import type { SpeedCommand } from "./shortcuts";

type View = "reader" | "outline" | "image-preview";
type Command = SpeedCommand | "toggle";
export interface VideoState { score: number; rate: number; pip: boolean }
type Run = (action: Command) => Promise<void>;
export type PageTools = {
  commands: Partial<Record<FeatureID, Run>>;
  active: Partial<Record<FeatureID | "keys", AbortController>>;
  video?: () => VideoState | null;
};

declare global {
  // chrome.scripting 的 ISOLATED world，原始网页不能取得这个对象。
  var __volairAir: PageTools | undefined;
}

export const page = globalThis.__volairAir ??= {commands: {}, active: {}} as PageTools;
export const stopped = () => Error("本页操作已取消");

// 只允许本扩展的顶层试用页临时使用工具。普通网页不能通过路径、参数或消息开启试用。
export function isTrialPage(): boolean {
  return window === window.top && location.protocol === "chrome-extension:" &&
    location.hostname === chrome.runtime?.id && location.pathname === "/trial.html";
}

export function hostAvailable(): boolean {
  try { return Boolean(chrome.runtime?.id); } catch { return false; }
}

// 浏览器停用整个扩展时不会下发设置事件，不能让模态视图留在网页上。
// 只有正在展示界面时才检查宿主。普通浏览、按键和悬停待命没有定时器。
function watchHost(scope:AbortController) {
  const check = () => { if (!hostAvailable()) scope.abort(); };
  const timer = window.setInterval(check, 750);
  scope.signal.addEventListener("abort", () => clearInterval(timer), {once:true});
  window.addEventListener("focus", check, {signal:scope.signal});
  document.addEventListener("visibilitychange", check, {signal:scope.signal});
}

function lifetime(id: keyof PageTools["active"]): AbortController {
  const scope = new AbortController();
  page.active[id] = scope;
  const stop = () => scope.abort();
  scope.signal.addEventListener("abort", () => {
    if (page.active[id] === scope) delete page.active[id];
  }, {once:true});
  window.addEventListener("pagehide", stop, {once:true, signal:scope.signal});
  if (id === "reader" || id === "outline" || id === "pip") watchHost(scope);
  return scope;
}

function subscribe<K extends FeatureID>(id: K, scope: AbortController, changed: (settings: Settings[K]) => void) {
  const key = storageKey(id);
  const listener = (changes: Record<string, chrome.storage.StorageChange>) => {
    if (changes[key] && !scope.signal.aborted) changed(parse(id, changes[key].newValue));
  };
  chrome.storage.local.onChanged.addListener(listener);
  scope.signal.addEventListener("abort", () => {
    if (hostAvailable()) chrome.storage.local.onChanged.removeListener(listener);
  }, {once:true});
}

type Refresh<K extends FeatureID> = (settings: Settings[K]) => void;
type Mount<K extends FeatureID> = (settings: Settings[K], signal: AbortSignal, close: () => void) => void | Refresh<K>;

export function registerView<K extends View>(id: K, mount: Mount<K>) {
  async function open(auto: boolean) {
    if (page.active[id]) return;
    const scope = lifetime(id);
    const close = () => scope.abort();
    const valid = (s: Settings[K]) => isTrialPage() ||
      (s.enabled && (!auto || applies(s as Settings[AutoID], sitePattern(location.href))));
    try {
      let latest: Settings[K] | undefined;
      let refresh: void | Refresh<K>;
      subscribe(id, scope, value => {
        if (!valid(value)) return close();
        latest = value;
        refresh?.(value);
      });
      const loaded = await read(id);
      if (scope.signal.aborted) return;
      const settings = latest ?? loaded;
      if (!valid(settings)) throw stopped();
      if (id !== "image-preview") {
        const path = location.pathname + location.search;
        (window as Window & {navigation?: EventTarget}).navigation?.addEventListener("currententrychange", () => {
          if (path !== location.pathname + location.search) close();
        }, {signal:scope.signal});
      }
      refresh = mount(settings, scope.signal, close);
    } catch (error) {
      close();
      throw error;
    }
  }
  page.commands[id] = async () => {
    const existing = page.active[id];
    if (existing) existing.abort();
    else await open(false);
  };
  return () => open(true);
}

// 跨域播放器本身获得授权还不够，顶层网站也必须允许自动快捷键。
function keysAllowed(settings: Settings["speed"]) {
  if (isTrialPage()) return true;
  if (!applies(settings, sitePattern(location.href))) return false;
  if (window === window.top) return true;
  const origins = location.ancestorOrigins;
  return !!origins?.length && applies(settings, sitePattern(origins[origins.length - 1]));
}

export function automaticKeys(start: Mount<"speed">) {
  if (page.active.keys) return;
  const scope = lifetime("keys");
  const close = () => scope.abort();
  subscribe("speed", scope, settings => {
    close();
    if (keysAllowed(settings)) runOnLoad("keys", () => automaticKeys(start));
  });
  void read("speed").then(settings => {
    if (scope.signal.aborted || !keysAllowed(settings)) return close();
    start(settings, scope.signal, close);
  }).catch(close);
}

// 从往返缓存恢复时，重新核对本页的自动权限；不恢复上次的手动阅读浮层。
export function runOnLoad(id: "keys" | "image-preview", start: () => void | Promise<void>) {
  if (page.active[id] || !hostAvailable()) return;
  void Promise.resolve(start()).catch(() => {});
  const scope = page.active[id] as AbortController | undefined;
  if (!scope) return;
  const park = (event:PageTransitionEvent) => {
    if (event.persisted) {
      window.addEventListener("pageshow", () => runOnLoad(id, start), {once:true});
    }
  };
  // pagehide 回调先于 lifetime 的冒泡清理执行。显式停用时直接解除。
  window.addEventListener("pagehide", park, {capture:true, once:true, signal:scope.signal});
}

export function markPicture(video: HTMLVideoElement) {
  page.active.pip?.abort();
  const scope = lifetime("pip");
  video.addEventListener("leavepictureinpicture", () => scope.abort(), {once:true, signal:scope.signal});
  if (!isTrialPage()) subscribe("pip", scope, settings => { if (!settings.enabled) scope.abort(); });
  scope.signal.addEventListener("abort", () => {
    if ((video.getRootNode() as Document | ShadowRoot).pictureInPictureElement === video) {
      void document.exitPictureInPicture().catch(() => {});
    }
  }, {once:true});
}
