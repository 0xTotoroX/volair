// [INPUT] 当前标签所选视频的实际播放速度。
// [OUTPUT] 工具栏的倍速图标与完整悬停说明，离开视频时恢复应用图标。
// [POS] 浏览器后台使用，按屏幕缩放生成独立位图。
// [PROTOCOL] 每个位置只绘制一个图形，不在应用图标上叠字。
import { purple, darkAccent } from "./theme.mjs";

export function rateLabel(rate?:number) {
  if (rate == null || !Number.isFinite(rate) || rate <= 0) return "";
  return String(+rate.toFixed(2));
}

export function rateIcon(value:string, size:number) {
  const canvas = new OffscreenCanvas(size,size);
  const ctx = canvas.getContext("2d")!;
  const scale = size / 16;
  ctx.scale(scale,scale);
  ctx.fillStyle = purple;
  ctx.strokeStyle = darkAccent;
  ctx.lineWidth = 0.65;
  ctx.beginPath();
  ctx.roundRect(0.35,0.35,15.3,15.3,4);
  ctx.fill();
  ctx.stroke();

  const label = value.length === 1 ? value + "×" : value;
  ctx.font = value.length > 3 ? "bold 11px Arial, sans-serif" : "bold 12px Arial, sans-serif";
  ctx.fillStyle = "#fff";
  const m = ctx.measureText(label);
  const width = m.actualBoundingBoxLeft + m.actualBoundingBoxRight;
  ctx.translate(8,8);
  ctx.scale(Math.min(1,12.8/width),1);
  ctx.fillText(label,(m.actualBoundingBoxLeft-m.actualBoundingBoxRight)/2,
    (m.actualBoundingBoxAscent-m.actualBoundingBoxDescent)/2);
  return ctx.getImageData(0,0,size,size);
}

export async function showRateIcon(tabId:number, rate?:number) {
  const value = rateLabel(rate);
  const action = chrome.runtime.getManifest().action!;
  const title = value ? "Air · " + value + "×" : action.default_title!;
  const icon = value
    ? {imageData:Object.fromEntries([16,24,32,48].map(size=>[size,rateIcon(value,size)]))}
    : {path:action.default_icon!};
  await Promise.all([
    chrome.action.setBadgeText({tabId,text:""}),
    chrome.action.setIcon({tabId,...icon}),
    chrome.action.setTitle({tabId,title}),
  ]);
}
