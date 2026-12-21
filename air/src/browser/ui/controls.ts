// [INPUT] 浏览器功能名、图标与当前状态。
// [OUTPUT] 弹窗及设置页共用的原生可聚焦控件。
// [POS] SVG 仅使用此处定义的路径，网页文字通过 textContent 设置。
// [PROTOCOL] 保持两处图形、操作含义与读屏名称一致。
import { el } from "../../utils";
export { el };

const paths = {
  tabs: "M5 8h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2ZM6 4h12M3 12h18",
  reader: "M12 6Q7 3 2.5 5v14Q7 17 12 20Q17 17 21.5 19V5Q17 3 12 6v14",
  outline: "M3 5h2m4 0h12M3 12h2m4 0h9M3 19h2m4 0h12",
  speed: "M3 18a10 10 0 1 1 18 0M12 14l5-6M13.5 15a1.5 1.5 0 1 1-3 0 1.5 1.5 0 1 1 3 0M5.5 13h1M8 8l.7.8",
  pip: "M20.5 9V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h4m4-7h8v7h-8zM6.5 7.5l3.5 3.5M7 11h3V8",
  play: "M7 4.5 19 12 7 19.5Z",
  pause: "M8 5v14m8-14v14",
  sound: "M3 9h4l5-4v14l-5-4H3zM16 9a4.5 4.5 0 0 1 0 6M18.5 6a8 8 0 0 1 0 12",
  mute: "M3 9h4l5-4v14l-5-4H3zM16 10l5 5m0-5-5 5",
  "image-preview": "M5 3.5h14q2 0 2 2v13q0 2-2 2H5q-2 0-2-2v-13q0-2 2-2ZM3 17l5-5 4 4 4-6 5 6M10 8a1.25 1.25 0 1 1-2.5 0 1.25 1.25 0 1 1 2.5 0Z",
  settings: "M14 3l.7 2.4 1.6.9 2.4-.5 2 3.4-1.7 1.9v1.8l1.7 1.9-2 3.4-2.4-.5-1.6.9L14 21h-4l-.7-2.4-1.6-.9-2.4.5-2-3.4L5 12.9v-1.8L3.3 9.2l2-3.4 2.4.5 1.6-.9L10 3zM15.4 12a3.4 3.4 0 1 1-6.8 0 3.4 3.4 0 1 1 6.8 0",
  modules: "M4 5h5v5H4zM15 5h5v5h-5zM4 15h5v5H4zM15 15h5v5h-5z",
  keys: "M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2ZM6 9h.1m3.9 0h.1m3.9 0h.1m3.9 0h.1M6 12h.1m3.9 0h.1m3.9 0h.1m3.9 0h.1M8 15h8",
  sites: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM3 12h18M12 3c-5 5-5 13 0 18 5-5 5-13 0-18Z",
  font: "M2 19 8 4l6 15M4 14h8m3-3q5-2 5 2v6m0-4q-6-.5-5 3 1 3 5-1",
  plus: "M5 12h14M12 5v14",
  minus: "M5 12h14",
  next: "m9 6 6 6-6 6",
  edit: "M3 7h11m4 0h3m-18 10h3m4 0h11M18 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0M10 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0",
  check: "m4.5 12 5 5L20 6.5",
  refresh: "M20 10a8.25 8.25 0 1 0-1 7M20 5v5h-5",
  close: "M6 6l12 12M6 18 18 6",
};
export type Icon = keyof typeof paths;
export function icon(key:Icon) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox","0 0 24 24");
  svg.setAttribute("aria-hidden","true");
  svg.setAttribute("focusable","false");
  const path = document.createElementNS(ns,"path");
  path.setAttribute("d",paths[key]);
  svg.append(path);
  return svg;
}

export function button(title:string, name?:Icon, text?:string) {
  const b = el("button", {type:"button", title, attrs:{"aria-label":title}});
  if (name) b.append(icon(name));
  if (text) b.append(text);
  return b;
}

export function text(tag:"h1"|"h2"|"span"|"p"|"strong"|"small", content:string, className="") {
  return el(tag, {text:content,className});
}

export function toggle(title:string, on:boolean) {
  const control = el("input", {type:"checkbox",className:"switch",checked:on,attrs:{role:"switch","aria-label":title}});
  return control;
}

export function showError(error:unknown) {
  const host = document.querySelector<HTMLElement>("#notice")!;
  const message = error instanceof Error ? error.message : "";
  host.textContent = /[\u4e00-\u9fff]/.test(message) ? message.slice(0,120) : "操作未完成，请重新打开 Air 再试";
  host.hidden = false;
}
export function dismiss() { document.querySelector<HTMLElement>("#notice")!.hidden = true; }
