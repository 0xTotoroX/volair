// [INPUT] 已选中的 HTML 视频及加速、减速、恢复动作或指定倍速。
// [OUTPUT] 调用后实际读回的播放速度。
// [POS] 浏览器 Air 的独立视频调速模块。
// [PROTOCOL] 只写当前播放速度，保留视频的暂停状态和播放位置。

export type SpeedAction = "increase" | "decrease" | "reset" | number;

const minimumRate = 0.25;
const maximumRate = 4;
const rateStep = 0.5;

export function validRate(value:unknown): value is number {
  return typeof value === "number" && value >= minimumRate && value <= maximumRate;
}

export function changeSpeed(video: HTMLVideoElement, action: SpeedAction): number {
  const current = video.playbackRate;
  // 外部速度已经越界时，仅向允许区间的操作才调整速度。
  if ((action === "increase" && current >= maximumRate)
    || (action === "decrease" && current <= minimumRate)) return current;

  if (typeof action === "number" && !Number.isFinite(action)) throw Error("无效的倍速");
  const requested = typeof action === "number" ? action : action === "reset" ? 1 : current + (action === "increase" ? rateStep : -rateStep);
  const rate = Math.min(maximumRate, Math.max(minimumRate, requested));
  if (rate !== current) video.playbackRate = rate;
  return video.playbackRate;
}
