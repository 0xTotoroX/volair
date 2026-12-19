// [INPUT] 已授权的顶层页面、鼠标左边缘停留、启用的网页工具和当前文档。
// [OUTPUT] 临时显示一行可直接点击的工具，沿用弹窗的文档校验和各模块命令。
// [POS] 与倍速快捷键、图片悬停独立。未触发时不挂载界面，不扫描页面。
// [PROTOCOL] 不占用网页边缘，不接管拖动或输入。移开、失焦、导航及停用时释放。
import { edgeKey, features, names, readAll, storageKey, type FeatureID } from "../core/settings";
import { hostAvailable, page, type Command, type VideoState } from "../core/page";
import { speedPresets } from "../core/shortcuts";
import { observeReadingRegion, installStyle } from "../shared/reading";
import { button, el, type Icon } from "../ui/controls";

const css = `
:host { all:initial !important; position:fixed !important; left:9px !important; top:var(--air-edge-top) !important; z-index:2147483647 !important;
  font:14px/1.3 system-ui,sans-serif !important; direction:ltr !important; color-scheme:light dark !important; }
nav,.rates,output { display:flex; align-items:center; gap:1px; padding:4px; box-sizing:border-box;
  max-width:calc(100vw - 18px); flex-wrap:wrap; background:light-dark(#fff,#272729);
  color:light-dark(#242423,#efefec); border:1px solid light-dark(#dededd,#49494b);
  border-radius:13px; box-shadow:0 2px 9px #0002; }
button { display:grid; place-items:center; min-width:34px; height:34px; background:none; padding:0 6px;
  border:0; border-radius:9px; color:inherit; font:inherit; font-variant-numeric:tabular-nums; cursor:pointer; }
button:hover,button:focus-visible { background:light-dark(#f0f0f1,#414145); }
button[aria-pressed=true] { color:light-dark(#245db8,#aacaff); background:light-dark(#e8f0ff,#273851); }
button:disabled { opacity:.4; cursor:default; }
svg { width:18px; height:18px; fill:none; stroke:currentColor; stroke-width:1.7; stroke-linecap:round; stroke-linejoin:round; }
/* 让倍速按钮的悬停区一直延伸到下一排，慢速移动也不会穿过空隙。 */
.speed { display:flex; align-items:center; margin-block:-5px; padding-block:5px; }
.current { font-weight:600; min-width:45px; }
.rates,output { position:absolute; left:max(0px, calc(100% - 240px)); top:calc(100% - 1px); display:none; }
.speed:hover .rates,.speed:focus-within .rates { display:flex; width:max-content; }
output:not(:empty) { display:block; z-index:1; width:max-content; padding:8px 12px; }
.up .rates,.up output { top:auto; bottom:calc(100% - 1px); }
nav:empty { display:none; }
`;

function start() {
  if (window !== window.top || page.edge || !hostAvailable()) return;
  const scope = new AbortController();
  const {signal} = scope;
  page.edge = scope;
  let parent:HTMLElement | undefined;
  let bar:HTMLElement | undefined;
  let pending:number | undefined;
  let leaving:number | undefined;
  let guard:number | undefined;
  let revision = 0;
  function hide() {
    ++revision;
    clearTimeout(pending);
    clearTimeout(leaving);
    clearInterval(guard);
    pending = leaving = guard = undefined;
    bar?.remove();
    bar = undefined;
  }
  observeReadingRegion(region => {
    hide();
    parent = region?.scroller.closest("dialog") ?? undefined;
  },signal);

  async function open(y:number) {
    const seq = ++revision;
    const settings = await readAll();
    if (seq !== revision || signal.aborted || document.hidden) return;
    // :host 的 all:initial !important 会覆盖外部内联 top。只传入不受 all 重置的自定义属性。
    const host = el("div",{attrs:{"data-air-edge":""}});
    const shadow = host.attachShadow({mode:"closed"});
    installStyle(shadow,css);
    const nav = el("nav",{attrs:{"aria-label":"Air 快捷栏"}});
    const notice = document.createElement("output");
    const top = Math.max(6,Math.min(y-22,innerHeight-52));
    host.style.setProperty("--air-edge-top",top+"px","important");
    if (top > innerHeight-104) nav.className = "up";
    shadow.append(nav);
    let busy = false;
    const request = (tool:FeatureID|"inspect",action?:Command) =>
      chrome.runtime.sendMessage({type:"air.edge",tool,action}) as Promise<{rate?:number;video?:VideoState;error?:string}>;
    function control(id:FeatureID, label:string, glyph?:Icon, value?:string, action?:Command) {
      const btn = button(label,glyph,value);
      btn.addEventListener("click",async e => {
        if (!e.isTrusted || busy || !host.isConnected) return;
        busy = true;
        notice.textContent = "";
        try {
          const result = await request(id,action);
          if (seq !== revision) return;
          if (result.error) notice.textContent = result.error;
          else if (id === "speed" && result.rate) paint(result.rate);
          else hide();
        } catch { if (seq === revision) hide(); }
        finally { busy = false; }
      });
      return btn;
    }
    for (const id of ["reader","outline","image-preview"] as const) {
      if (!settings[id]?.enabled) continue;
      const active = !!page.active[id];
      const btn = control(id,(active ? "关闭" : "开启")+names[id],id);
      btn.setAttribute("aria-pressed",String(active));
      nav.append(btn);
    }
    const paint = (rate:number) => {
      const current = nav.querySelector(".current");
      if (current) {
        current.textContent = +rate.toFixed(2)+"×";
        current.setAttribute("aria-label","当前 "+current.textContent+"，恢复原速");
      }
      const down = nav.querySelector<HTMLButtonElement>(".speed > button:first-child");
      const up = nav.querySelector<HTMLButtonElement>(".speed > button:nth-child(3)");
      if (down && up) {
        down.disabled = rate <= 0.25;
        up.disabled = rate >= 4;
      }
      for (const btn of nav.querySelectorAll<HTMLButtonElement>("[data-rate]")) {
        btn.setAttribute("aria-pressed",String(+btn.dataset.rate! === rate));
      }
    };
    bar = host;
    const fullscreen = document.fullscreenElement;
    (parent ?? (fullscreen && !(fullscreen instanceof HTMLVideoElement) ? fullscreen : document.documentElement)).append(host);
    guard = window.setInterval(() => { if (!hostAvailable()) scope.abort(); },750);
    if (settings.speed?.enabled || settings.pip?.enabled) {
      const {video} = await request("inspect");
      if (seq !== revision) return;
      if (video && settings.pip?.enabled) {
        const pip = control("pip",video.pip ? "退出画中画" : "画中画","pip");
        pip.setAttribute("aria-pressed",String(video.pip));
        nav.append(pip);
      }
      if (video && settings.speed?.enabled) {
        const speed = el("div",{className:"speed"});
        const rates = el("div",{className:"rates"});
        const current = control("speed","恢复原速",undefined,"","reset");
        current.className = "current";
        for (const rate of speedPresets) {
          const btn = control("speed","切换到 "+rate+" 倍速",undefined,String(rate),rate);
          btn.dataset.rate = String(rate);
          rates.append(btn);
        }
        speed.append(control("speed","降低 0.5 倍速","minus",undefined,"decrease"),current,
          control("speed","增加 0.5 倍速","plus",undefined,"increase"),rates);
        nav.append(speed);
        paint(video.rate);
      }
    }
    if (!nav.childElementCount) return hide();
    nav.append(notice);
  }

  document.addEventListener("pointermove",e => {
    if (!e.isTrusted || e.pointerType !== "mouse") return;
    if (!bar && !pending && (e.clientX > 6 || e.buttons)) return;
    if (!hostAvailable()) return scope.abort();
    if (bar && (bar.matches(":hover") || (e.clientX <= 9 && Math.abs(e.clientY - bar.getBoundingClientRect().top - 22) <= 34))) {
      clearTimeout(leaving);
      leaving = undefined;
      return;
    }
    if (bar) {
      leaving ??= window.setTimeout(hide,160);
    } else if (e.clientX > 6 || e.buttons || e.clientY < 4 || e.clientY > innerHeight-4) hide();
    else if (!pending) {
      const y = e.clientY;
      pending = window.setTimeout(() => {
        const expected = revision + 1;
        void open(y).catch(() => { if (revision === expected) hide(); });
      },160);
    }
  },{capture:true,passive:true,signal});
  document.addEventListener("pointerdown",e => {
    if ((bar || pending) && !bar?.matches(":hover")) hide();
  },{capture:true,passive:true,signal});
  document.addEventListener("pointerout",e => { if (!e.relatedTarget) hide(); },{signal});
  window.addEventListener("keydown",e => { if (e.key === "Escape") hide(); },{signal});
  for (const type of ["blur","resize","scroll","visibilitychange","fullscreenchange"]) {
    window.addEventListener(type,hide,{signal,capture:true});
  }
  const onChange = (changes:Record<string,chrome.storage.StorageChange>) => {
    if (changes[edgeKey]?.newValue === false) return scope.abort();
    if (features.some(id=>changes[storageKey(id)])) {
      hide();
      void readAll().then(values => { if (!features.some(id=>values[id].enabled)) scope.abort(); });
    }
  };
  chrome.storage.local.onChanged.addListener(onChange);
  window.addEventListener("pagehide",e => {
    scope.abort();
    if (e.persisted) window.addEventListener("pageshow",() => {
      if (hostAvailable()) void chrome.storage.local.get(edgeKey).then(prefs => { if (prefs[edgeKey] !== false) start(); });
    },{once:true});
  },{signal});
  signal.addEventListener("abort",() => {
    hide();
    delete page.edge;
    if (hostAvailable()) chrome.storage.local.onChanged.removeListener(onChange);
  },{once:true});
}
start();
