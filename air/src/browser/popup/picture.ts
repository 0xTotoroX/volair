// [INPUT] 已打开面板的原网页及其当前原生画中画视频。
// [OUTPUT] 与小窗同步的进度、播放和音量控件，关闭面板即释放。
// [POS] 仅补充浏览器原生小窗，不替换播放器，不向后台发送时长或播放位置。
// [PROTOCOL] 拖动时只预览时间，松手才写入。失焦、切源、换窗或停用后丢弃旧操作。
import { pictureVideo } from "../shared/video";
import { button, el, icon, type Icon } from "../ui/controls";

export function clockLabel(value:number) {
  const total = Math.max(0, Math.floor(value));
  const hours = Math.floor(total / 3600);
  const pad = (n:number) => String(n).padStart(2,"0");
  const minutes = Math.floor(total / 60) % 60;
  return (hours ? hours + ":" + pad(minutes) : minutes) + ":" + pad(total % 60);
}

// 只允许点播定位。播放器可能只开放部分区间，断开的地方取最近的可达端点。
export function seekTarget(video:HTMLVideoElement, target:number): number | undefined {
  const {duration, seekable} = video;
  if (!Number.isFinite(duration) || duration <= 0 || !Number.isFinite(target)) return;
  let best:number | undefined;
  for (let i=0; i<seekable.length; i++) {
    const from = Math.max(0,seekable.start(i));
    const to = Math.min(duration,seekable.end(i));
    if (!(to > from)) continue;
    const value = Math.min(to,Math.max(from,target));
    if (best === undefined || Math.abs(value-target) < Math.abs(best-target)) best = value;
  }
  return best;
}

function mark(btn:HTMLButtonElement, label:string, glyph:Icon) {
  if (btn.title === label) return;
  btn.title = label;
  btn.setAttribute("aria-label",label);
  btn.replaceChildren(icon(glyph));
}

export function pictureControls(panel:AbortSignal, showError:(error:unknown)=>void) {
  let active:HTMLVideoElement | null = null;
  let scope:AbortController | undefined;
  function clear() { scope?.abort(); }
  panel.addEventListener("abort",clear,{once:true});
  return (box?:HTMLElement) => {
    const video = box && pictureVideo();
    if (video && video === active && box.querySelector(".picture")) return;
    clear();
    if (!video || !box || panel.aborted) return;
    active = video;
    scope = new AbortController();
    const {signal} = scope;
    const progress = el("input",{type:"range",attrs:{min:"0",step:"any","aria-label":"播放进度"}});
    const play = button("");
    const time = el("span");
    const mute = button("");
    const volume = el("input",{type:"range",attrs:{min:"0",max:"100","aria-label":"音量"}});
    const group = el("div",{className:"picture",attrs:{role:"group","aria-label":"画中画控制"}},
      [progress,el("div",{},[play,time,mute,volume])]);
    box.append(group);

    let preview = false;
    const current = () => !signal.aborted && pictureVideo() === video && group.isConnected;
    const paint = (value:number) => {
      progress.value = String(value);
      progress.style.setProperty("--level", (100 * value / video.duration) + "%");
      time.textContent = clockLabel(value) + " / " + clockLabel(video.duration);
      progress.setAttribute("aria-valuetext",time.textContent);
    };
    const syncTime = () => {
      if (preview) return;
      const position = seekTarget(video,video.currentTime);
      progress.hidden = time.hidden = position === undefined;
      if (position === undefined) return;
      progress.max = String(video.duration);
      paint(video.currentTime);
    };
    const sync = () => {
      const paused = video.paused || video.ended;
      mark(play,paused ? "播放" : "暂停",paused ? "play" : "pause");
      const silent = video.muted || video.volume === 0;
      mark(mute,silent ? "取消静音" : "静音",silent ? "mute" : "sound");
      volume.value = String(silent ? 0 : Math.round(video.volume * 100));
      volume.style.setProperty("--level",volume.value + "%");
      volume.setAttribute("aria-valuetext",volume.value + "%");
    };
    const cancel = () => { preview = false; syncTime(); };
    progress.addEventListener("input", event => {
      if (!event.isTrusted || !current()) return;
      preview = true;
      paint(progress.valueAsNumber);
    }, {signal});
    progress.addEventListener("change", event => {
      if (!event.isTrusted || !current() || !preview) return;
      const target = seekTarget(video,progress.valueAsNumber);
      try { if (target !== undefined) video.currentTime = target; }
      catch { showError(Error("播放器不支持定位到这里")); }
      finally { cancel(); }
    }, {signal});
    progress.addEventListener("pointercancel",cancel,{signal});
    progress.addEventListener("blur",cancel,{signal});
    play.onclick = () => {
      if (!current()) return;
      if (video.paused || video.ended) void video.play().catch(() => {
        if (current()) showError(Error("请在原播放器继续播放"));
      });
      else video.pause();
    };
    mute.onclick = () => {
      if (!current()) return;
      if (!video.volume) { video.volume = 0.5; video.muted = false; }
      else video.muted = !video.muted;
    };
    volume.addEventListener("input", event => {
      if (!event.isTrusted || !current()) return;
      video.volume = volume.valueAsNumber / 100;
      video.muted = !video.volume;
      sync();
    }, {signal});
    for (const type of ["play","pause","ended","volumechange"]) video.addEventListener(type,sync,{signal});
    for (const type of ["timeupdate","durationchange","progress","seeked"]) video.addEventListener(type,syncTime,{signal});
    for (const type of ["leavepictureinpicture","error","emptied"]) video.addEventListener(type,clear,{signal});
    signal.addEventListener("abort", () => {
      active = null;
      scope = undefined;
      group.remove();
    }, {once:true});
    syncTime();
    sync();
  };
}
