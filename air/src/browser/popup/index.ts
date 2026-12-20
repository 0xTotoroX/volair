// [INPUT] 用户主动触发的工具栏动作、当前文档、独立工具设置和播放器回读。
// [OUTPUT] 在页面顶层切换一个圆角面板，只有可信按键和点击能发出操作。
// [POS] 普通网页按需注入，Air 自己的页面只在收到本标签的激活消息时显示。
// [PROTOCOL] 关闭后解除所有监听。面板外的点击交还网页，旧面板的结果不能更新新面板。
import { features, names, read, readAll, type FeatureID, type Settings } from "../core/settings";
import { hostAvailable, page, togglePanel } from "../core/page";
import { speedCommand, speedPresets, type SpeedCommand } from "../core/shortcuts";
import { activeElement, installStyle, observeReadingRegion } from "../shared/reading";
import { inspectVideo } from "../shared/video";
import { button, el, icon, text, toggle } from "../ui/controls";
import type { PanelRequest, PanelResult } from "./bridge";
import { pictureControls } from "./picture";
import { placePanel } from "./position";
import { panelStyle } from "./style";

const ownPage = location.protocol === "chrome-extension:";
type ViewID = "reader" | "outline" | "image-preview";

async function send(request:PanelRequest):Promise<PanelResult> {
  const result:PanelResult = await chrome.runtime.sendMessage({type:"air.panel",request});
  if (!result || result.error) throw Error(result?.error || "操作未完成，请重新打开 Air");
  return result;
}

function mount(scope:AbortController) {
  const {signal} = scope;
  const close = () => scope.abort();
  const previous = activeElement();
  const host = el("div",{attrs:{"data-air-panel":""}});
  const root = host.attachShadow({mode:"closed"});
  installStyle(root,panelStyle);
  const panel = el("section",{className:"panel",attrs:{role:"dialog","aria-label":"Air 网页工具",
    popover:"manual",tabindex:"-1",lang:"zh-CN",dir:"ltr"}});
  const manage = button("选择工具","edit");
  const options = button("打开设置","settings");
  const nav = el("nav",{attrs:{"aria-label":"工具设置"}},[manage,options]);
  const tools = el("main",{id:"tools"});
  const notice = el("p",{attrs:{role:"alert"}});
  const finish = button("完成选择",undefined,"完成");
  finish.className = "finish";
  notice.hidden = finish.hidden = true;
  panel.append(el("header",{},[text("span","Air","brand"),nav]),tools,notice,finish);
  root.append(panel);

  let config:Settings;
  let editing = ownPage;
  let busy = false;
  let revision = 0;
  let media:PanelResult["video"];
  let mediaBox:HTMLElement | undefined;
  const picture = pictureControls(signal,showError);
  let timer:number | undefined;
  let probeTicket:string | undefined;

  function showError(error:unknown) {
    if (signal.aborted) return;
    const message = error instanceof Error ? error.message : "";
    notice.textContent = /[\u4e00-\u9fff]/.test(message) ? message.slice(0,120) : "操作未完成，请重新打开 Air";
    notice.hidden = false;
  }

  function selection() {
    tools.setAttribute("aria-label","选择网页工具");
    finish.hidden = !features.some(id => config[id].enabled);
    for (const id of features) {
      const control = toggle(names[id],config[id].enabled);
      const row = el("label",{className:"choice",attrs:{"data-tool":id}},
        [icon(id),text("span",names[id]),control]);
      tools.append(row);
      control.onchange = async event => {
        if (!event.isTrusted || signal.aborted) return;
        const focused = root.activeElement === control;
        if (focused) panel.focus({preventScroll:true});
        control.disabled = finish.disabled = true;
        notice.hidden = true;
        try {
          const result = await send({kind:"enable",id,enabled:control.checked});
          control.checked = result.enabled === true;
        } catch (error) {
          control.checked = await read(id).then(value=>value.enabled).catch(()=>!control.checked);
          showError(error);
        } finally {
          control.disabled = false;
          if (focused && root.activeElement === panel) control.focus({preventScroll:true});
          finish.hidden = !tools.querySelector("input:checked");
          finish.disabled = !!tools.querySelector("input:disabled");
        }
      };
    }
  }

  function mark(btn:HTMLButtonElement,id:ViewID|"pip",on:boolean) {
    btn.title = (on ? "关闭" : "开启")+names[id];
    btn.setAttribute("aria-label",btn.title);
    btn.setAttribute("aria-pressed",String(on));
    btn.querySelector(".check")?.remove();
    if (on && id !== "pip") {
      const check = icon("check");
      check.classList.add("check");
      btn.append(check);
    }
  }

  function toolButton(id:ViewID|"pip",on:boolean) {
    const btn = button(names[id],id,names[id]);
    btn.dataset.tool = id;
    mark(btn,id,on);
    btn.onclick = () => {
      if (id === "pip") {
        if (media) void act({kind:"run",id,frame:media.documentId});
      } else void act({kind:"run",id});
    };
    return btn;
  }

  async function act(request:Extract<PanelRequest,{kind:"run"}>) {
    if (busy || signal.aborted) return;
    if (request.id === "speed" || request.id === "pip") {
      ++revision;
      probeTicket = undefined;
      clearTimeout(timer);
    }
    busy = true;
    notice.hidden = true;
    try {
      const result = await send(request);
      if (signal.aborted) return;
      if (request.id === "speed") {
        if (media?.documentId === request.frame && typeof result.rate === "number") {
          media.rate = result.rate;
          paintRate(result.rate);
        }
      } else if (request.id === "image-preview") {
        const btn = tools.querySelector<HTMLButtonElement>('[data-tool="image-preview"]');
        if (btn) mark(btn,request.id,!!page.active[request.id]);
      } else close();
    } catch (error) {
      showError(error);
      if (request.id === "speed" || request.id === "pip") void detect();
    } finally { busy = false; }
  }

  function speed(action:SpeedCommand|number) {
    if (media) void act({kind:"run",id:"speed",frame:media.documentId,action});
  }

  function paintRate(rate:number) {
    if (!mediaBox) return;
    for (const btn of mediaBox.querySelectorAll<HTMLButtonElement>("[data-action]")) {
      const action = btn.dataset.action;
      if (action === "reset") {
        btn.textContent = +rate.toFixed(2)+"×";
        btn.setAttribute("aria-label","当前 "+btn.textContent+"，恢复原速");
      } else if (action === "increase") btn.disabled = rate >= 4;
      else if (action === "decrease") btn.disabled = rate <= 0.25;
      else btn.setAttribute("aria-pressed",String(Number(action) === rate));
    }
  }

  function speedButtons(row:HTMLElement,box:HTMLElement) {
    const steps = el("div",{className:"stepper",attrs:{role:"group","aria-label":"视频倍速","data-tool":"speed"}});
    for (const [action,label,glyph] of [["decrease","降低 0.5 倍速","minus"],["reset","恢复原速",undefined],
      ["increase","增加 0.5 倍速","plus"]] as const) {
      const btn = button(label,glyph);
      btn.dataset.action = action;
      btn.onclick = () => speed(action);
      steps.append(btn);
    }
    row.append(steps);
    const presets = el("div",{className:"rates",attrs:{role:"group","aria-label":"常用倍速"}});
    for (const rate of speedPresets) {
      const btn = button("切换到 "+rate+" 倍速",undefined,String(rate));
      btn.dataset.action = String(rate);
      btn.onclick = () => speed(rate);
      presets.append(btn);
    }
    box.append(presets);
  }

  function retry(message:string) {
    picture();
    const btn = button("重新查找视频","refresh",message);
    btn.className = "retry";
    btn.onclick = () => { if (!busy) void detect(); };
    mediaBox?.replaceChildren(btn);
  }

  function displayMedia(video:PanelResult["video"]) {
    const box = mediaBox;
    if (!box || signal.aborted) return;
    clearTimeout(timer);
    const last = media;
    media = video;
    if (!video) {
      picture();
      box.replaceChildren();
      if (!tools.querySelector(".actions button")) retry("未找到视频，重新检测");
      return;
    }
    if (last?.documentId !== video.documentId || !box.querySelector(".media")) {
      const row = el("div",{className:"media"});
      box.replaceChildren(row);
      if (config.pip?.enabled) row.append(toolButton("pip",video.pip));
      if (config.speed?.enabled) speedButtons(row,box);
    }
    const pip = box.querySelector<HTMLButtonElement>('[data-tool="pip"]');
    if (pip) mark(pip,"pip",video.pip);
    picture(pip && video.pip ? box : undefined);
    paintRate(video.rate);
  }

  async function detect() {
    if (!mediaBox || signal.aborted) return;
    const seq = ++revision;
    clearTimeout(timer);
    probeTicket = undefined;
    // 按媒体事件维护的候选在本帧直接回读。没有自动授权时，仍可手动检查本页视频。
    const local = page.badgeVideo?.() ?? inspectVideo(page.trackVideo);
    const embedded = window.frames.length > 0 && !local?.pip;
    if (local) displayMedia({...local,documentId:"main"});
    else if (!embedded || media) displayMedia(undefined);
    if (!embedded) return;
    const ticket = probeTicket = crypto.getRandomValues(new Uint32Array(3)).join("-");
    timer = window.setTimeout(() => {
      if (seq === revision && !media) retry("视频检测较慢，重新检测");
    },1800);
    try {
      const result = await send({kind:"media",ticket});
      if (seq === revision) displayMedia(result.video);
    } catch {
      if (seq === revision && !media) retry("无法读取视频，重新检测");
    } finally {
      if (seq === revision) {
        probeTicket = undefined;
        clearTimeout(timer);
      }
    }
  }

  async function refresh() {
    const seq = ++revision;
    probeTicket = undefined;
    clearTimeout(timer);
    notice.hidden = true;
    picture();
    media = mediaBox = undefined;
    const settings = await readAll();
    if (signal.aborted || seq !== revision) return;
    config = settings;
    finish.hidden = true;
    tools.replaceChildren();
    panel.focus({preventScroll:true});
    const available = features.filter(id=>config[id].enabled);
    manage.hidden = !available.length || editing;
    if (!available.length || editing) return selection();
    tools.setAttribute("aria-label","网页工具");
    const actions = el("div",{className:"actions"});
    for (const id of available) {
      if (id !== "speed" && id !== "pip") actions.append(toolButton(id,!!page.active[id]));
    }
    tools.append(actions);
    if (config.speed?.enabled || config.pip?.enabled) {
      mediaBox = el("div",{id:"media"});
      if (!actions.childElementCount) mediaBox.append(text("p","正在查找视频…"));
      tools.append(mediaBox);
      void detect();
    }
  }

  manage.onclick = () => {
    if (busy) return;
    editing = true;
    void refresh().catch(showError);
  };
  finish.onclick = () => {
    if (ownPage) return close();
    editing = false;
    void refresh().catch(showError);
  };
  options.onclick = () => { void send({kind:"settings"}).then(close,showError); };

  // 面板只接收自身的真实交互，不让冒泡的按键和点击触发播放器或原网页。
  panel.addEventListener("click",event => {
    if (!event.isTrusted) { event.stopImmediatePropagation(); event.preventDefault(); }
  },{capture:true,signal});
  for (const name of ["click","pointerdown","pointerup","mousedown","mouseup","keyup"]) {
    panel.addEventListener(name,event=>event.stopPropagation(),{signal});
  }
  window.addEventListener("keydown",event => {
    if (event.key !== "Escape" || !event.isTrusted || event.isComposing) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    close();
  },{capture:true,signal});
  panel.addEventListener("keydown",event => {
    event.stopPropagation();
    if (!event.isTrusted || event.isComposing) return;
    if (event.key === "Tab") {
      const list = [...panel.querySelectorAll<HTMLElement>("button:enabled:not([hidden]),input:enabled:not([hidden])")];
      const current = list.indexOf(root.activeElement as HTMLElement);
      if (list.length && (current < 0 || current === (event.shiftKey ? 0 : list.length-1))) {
        event.preventDefault();
        list[event.shiftKey ? list.length-1 : 0].focus({preventScroll:true});
      }
    } else if (!editing && config?.speed?.enabled && media) {
      const action = speedCommand(config.speed.keys,event,true);
      if (action) {
        event.preventDefault();
        if (!event.repeat) speed(action);
      }
    }
  },{signal});
  window.addEventListener("pointerdown",event => {
    if (!event.composedPath().includes(host)) close();
  },{capture:true,signal});
  window.addEventListener("blur",close,{signal});
  document.addEventListener("visibilitychange",() => { if (document.hidden) close(); },{signal});
  document.addEventListener("fullscreenchange",close,{signal});
  (window as Window & {navigation?:EventTarget}).navigation?.addEventListener("currententrychange",close,{signal});
  const onVideo = (msg:{type?:string;ticket?:string;video?:PanelResult["video"]},sender:chrome.runtime.MessageSender) => {
    if (sender.id !== chrome.runtime.id || sender.tab || !mediaBox || busy || signal.aborted) return;
    if (msg?.type === "air.videoCandidate") {
      if (probeTicket && msg.ticket === probeTicket && msg.video && msg.video.score > (media?.score ?? 1)) {
        displayMedia(msg.video);
      }
      return;
    }
    if (msg?.type !== "air.videoState" || !config?.speed?.enabled) return;
    if (probeTicket && (!msg.video || msg.video.score < (media?.score ?? 1))) return;
    probeTicket = undefined;
    ++revision;
    displayMedia(msg.video);
  };
  chrome.runtime.onMessage.addListener(onVideo);
  signal.addEventListener("abort",() => {
    ++revision;
    clearTimeout(timer);
    if (hostAvailable()) chrome.runtime.onMessage.removeListener(onVideo);
    const restore = !!root.activeElement;
    host.remove();
    if (restore && previous instanceof HTMLElement && previous.isConnected) previous.focus({preventScroll:true});
  },{once:true});

  // 在阅读对话框内打开时，面板必须仍然可操作。切换阅读区域会卸载旧面板。
  observeReadingRegion(region => {
    if (host.parentNode) return close();
    const parent = region?.scroller.closest("dialog") ?? document.querySelector("dialog:modal") ?? document.documentElement;
    parent.append(host);
  },signal);
  let zoom = 1;
  const position = () => placePanel(panel,zoom);
  if (position()) {
    void send({kind:"zoom"}).then(result => {
      if (signal.aborted || !result.zoom) return;
      zoom = result.zoom;
      position();
    }).catch(() => {});
  }
  window.addEventListener("resize",position,{signal});
  window.visualViewport?.addEventListener("resize",position,{signal});
  window.visualViewport?.addEventListener("scroll",position,{signal});
  // 宿主网页可能替换整个根节点。面板一并移除时立即把键盘交还给网页。
  const owner = host.parentNode;
  if (!owner) return close();
  const removed = new MutationObserver(() => { if (!host.isConnected) close(); });
  removed.observe(owner,{childList:true});
  signal.addEventListener("abort",() => removed.disconnect(),{once:true});
  panel.addEventListener("toggle",() => { if (!panel.matches(":popover-open")) close(); },{signal});
  panel.showPopover();
  panel.focus({preventScroll:true});
  void refresh().catch(showError);
}

function activate() {
  const scope = togglePanel();
  if (!scope) return;
  try { mount(scope); }
  catch (error) { scope.abort(); throw error; }
}

if (ownPage) {
  void chrome.tabs.getCurrent().then(tab => {
    if (tab?.id == null) return;
    chrome.runtime.onMessage.addListener((msg,sender,respond) => {
      if (sender.id !== chrome.runtime.id || sender.tab || msg?.type !== "air.ownPanel" || msg.tabId !== tab.id) return;
      activate();
      respond(true);
    });
  });
} else if (window === window.top) activate();
