// [INPUT] Air 按钮或授权快捷键选定的倍速、视频生命周期和本机存储。
// [OUTPUT] 所有获准网页共用一个倍速。只记实际接受的主动选择。
// [POS] 独立于模块开关、站点和键位，不因一次调速重注册全站脚本。
// [PROTOCOL] 没有记录时保留播放器默认值。自动恢复不写回，换源后的延迟重置只补一次。
import { changeSpeed, validRate, type SpeedAction } from "./index";

export const rateKey = "air.speed.rate.v1";

export function chooseSpeed(video:HTMLVideoElement, action:SpeedAction, selected?:(rate:number)=>void) {
  const before = video.playbackRate;
  const rate = changeSpeed(video, action);
  if (validRate(rate) && (rate !== before || rate === action || (action === "reset" && rate === 1))) {
    selected?.(rate);
    void chrome.storage.local.set({[rateKey]:rate}).catch(() => {});
  }
  return rate;
}

export function followSpeed(signal:AbortSignal, onExternalChange?:()=>void) {
  let rate:number | undefined;
  let known = false;
  let pending:Promise<void> | undefined;
  const startup = new WeakMap<HTMLVideoElement,number>();
  const select = (value:unknown) => {
    known = true;
    rate = validRate(value) ? value : undefined;
  };
  const update = (changes:Record<string,chrome.storage.StorageChange>) => {
    const change = changes[rateKey];
    if (!change || signal.aborted) return;
    const previous = rate;
    select(change.newValue);
    if (rate !== previous) onExternalChange?.();
  };
  let watching = false;
  const watch = () => {
    if (watching) return;
    watching = true;
    chrome.storage.local.onChanged.addListener(update);
    signal.addEventListener("abort", () => {
      if (chrome.runtime?.id) chrome.storage.local.onChanged.removeListener(update);
    }, {once:true});
  };

  const restore = (video:HTMLVideoElement) => {
    if (signal.aborted || !chrome.runtime?.id || !video.isConnected || video.error ||
        video.readyState < video.HAVE_METADATA || !video.videoWidth || !video.videoHeight) return;
    watch();
    if (!known) {
      // 多个播放器共用首次读取。读取期间的新选择优先于旧结果。
      pending ??= chrome.storage.local.get(rateKey).then(data => {
        if (!known) select(data[rateKey]);
      }).finally(() => { pending = undefined; });
      void pending.then(() => restore(video)).catch(() => {});
      return;
    }
    if (rate === undefined || video.playbackRate === rate) return;
    try { changeSpeed(video, rate); } catch { /* 个别播放器禁止调速，仍保留偏好供下一条视频使用。 */ }
  };
  function media(video:HTMLVideoElement, type:string) {
    if (type === "loadedmetadata" || type === "play") {
      startup.set(video, performance.now()+1500);
    } else if (type === "ratechange") {
      // 有的播放器在加载回调末尾才把速度重设为 1。避免与持续纠正倍速的网站相互触发。
      if (video.playbackRate !== 1 || rate === 1 || !rate || performance.now() > (startup.get(video) ?? -1)) return;
      startup.delete(video);
    } else if (type !== "loadeddata" && type !== "playing") return;
    restore(video);
  }
  return {select, restore, media};
}
