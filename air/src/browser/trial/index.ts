// [INPUT] 随包的本机文章、片段、当前排版和键位。没有网站授权或设置写入。
// [OUTPUT] 只在试用标签运行已打包的工具，按钮和速度显示回读播放器实际值。
// [POS] 用普通网页相同的五个入口和按键监听，不额外实现一套演示逻辑。
// [PROTOCOL] 读取构建清单，只加载实际存在的模块。试用文档不接受外部内容。
import { isTrialPage, page } from "../core/page";
import { features, names, parse, read, storageKey, type FeatureID } from "../core/settings";
import { speedKeys, type SpeedCommand } from "../core/shortcuts";
import { button, dismiss, icon, showError } from "../ui/controls";

const video = document.querySelector<HTMLVideoElement>("#clip")!;
const still = document.querySelector<HTMLImageElement>("#still")!;
const reading = document.querySelector<HTMLElement>("#reading")!;
const media = document.querySelector<HTMLElement>("#media")!;
const preview = document.querySelector<HTMLElement>("#preview")!;
document.querySelector("header a")!.append(icon("next"));

function loadEntry(id:FeatureID | "keys") {
  return new Promise<void>((resolve, reject) => {
    const script = document.createElement("script");
    script.onload = () => resolve();
    script.onerror = () => reject(Error("无法加载试用工具，请重新打开 Air"));
    script.src = chrome.runtime.getURL(id + ".js");
    document.head.append(script);
  });
}

function ensureVisible() {
  const rect = video.getBoundingClientRect();
  if (rect.bottom < 60 || rect.top > innerHeight - 60) video.scrollIntoView({block:"center",behavior:"instant"});
}

async function run(id:FeatureID, action:SpeedCommand | "toggle" = "toggle") {
  dismiss();
  if (id === "speed" || id === "pip") ensureVisible();
  const command = page.commands[id];
  if (!command) throw Error("工具尚未就绪");
  await command(action);
}

function control(id:"reader"|"outline"|"pip") {
  const item = button(names[id],id,names[id]);
  const container = id === "pip" ? "#picture" : "#text-actions";
  (id === "pip" ? media : reading).hidden = false;
  item.dataset.tool = id;
  const sync = () => {
    const active = id === "pip" ? document.pictureInPictureElement === video : !!page.active[id];
    const label = active && id === "pip" ? "退出画中画" : active && id === "outline" ? "收起大纲" : names[id];
    item.replaceChildren(icon(id), label);
    item.setAttribute("aria-pressed", String(active));
    item.setAttribute("aria-label", label);
    item.title = label;
  };
  item.onclick = async () => {
    try {
      await run(id);
      sync();
      page.active[id]?.signal.addEventListener("abort", sync, {once:true});
    } catch (error) { showError(error); }
  };
  if (id === "pip") {
    video.addEventListener("enterpictureinpicture",sync);
    video.addEventListener("leavepictureinpicture",sync);
  }
  sync();
  document.querySelector(container)!.append(item);
}

async function speed() {
  await loadEntry("keys");
  const hint = document.querySelector("#key-help")!;
  function showKeys(keys: typeof speedKeys) {
    hint.textContent = keys.increase === speedKeys.increase && keys.decrease === speedKeys.decrease
      ? "遥控器长按 ↑ 加速，长按 ↓ 减速。每次调 0.5 倍，点数字恢复原速。"
      : keys.increase + " 加速，" + keys.decrease + " 减速。点数字恢复原速。";
  }
  showKeys((await read("speed")).keys);
  chrome.storage.local.onChanged.addListener(changes => {
    const change = changes[storageKey("speed")];
    if (change) showKeys(parse("speed",change.newValue).keys);
  });
  media.hidden = false;
  document.querySelector<HTMLElement>("#speed")!.hidden = false;
  const down = button("降低 0.5 倍速","minus");
  const reset = button("恢复 1 倍速",undefined,"1×");
  const up = button("增加 0.5 倍速","plus");
  function sync() {
    reset.textContent = +video.playbackRate.toFixed(2) + "×";
    up.disabled = video.playbackRate >= 4;
    down.disabled = video.playbackRate <= 0.25;
  }
  for (const [btn,action] of [[down,"decrease"],[reset,"reset"],[up,"increase"]] as const) {
    btn.dataset.action = action;
    btn.onclick = () => void run("speed",action).then(sync).catch(showError);
    document.querySelector(".speed-controls")!.append(btn);
  }
  video.addEventListener("ratechange",sync);
  sync();
}

async function picture() {
  const config = await read("image-preview");
  const canvas = document.createElement("canvas");
  canvas.width = video.videoWidth;
  canvas.height = video.videoHeight;
  const ctx = canvas.getContext("2d");
  if (!ctx) throw Error("无法创建试用缩略图");
  ctx.drawImage(video,0,0);
  still.src = canvas.toDataURL("image/webp",0.94);
  const help = document.querySelector("#hover-help")!;
  function showHint(requireAlt:boolean) {
    help.textContent = requireAlt ? "按住 Alt 或 ⌥ 悬停放大。" : "悬停放大，移开收起。";
  }
  showHint(config.requireAlt);
  chrome.storage.local.onChanged.addListener(changes => {
    const change = changes[storageKey("image-preview")];
    if (change) showHint(parse("image-preview",change.newValue).requireAlt);
  });
  if (!page.active["image-preview"]) await run("image-preview");
  preview.hidden = false;
}

async function start() {
  if (!isTrialPage()) return;
  const loaded = await Promise.allSettled(features.map(id => loadEntry(id)));
  const available = features.filter((_,i) => loaded[i].status === "fulfilled");
  if (available.length !== features.length) showError(Error("部分工具未能加载，请重新打开试用页"));
  for (const id of ["reader","outline"] as const) if (available.includes(id)) control(id);
  if (!available.includes("reader") || !available.includes("outline")) {
    document.querySelector("#read-help")!.textContent = "点击按钮试用，按 Esc 返回。";
  }
  if (!available.some(id => id === "speed" || id === "pip" || id === "image-preview")) {
    video.hidden = true;
    return;
  }
  const ready = () => {
    if (available.includes("speed")) void speed().catch(showError);
    if (available.includes("pip")) control("pip");
    if (available.includes("image-preview")) void picture().catch(showError);
    if (!matchMedia("(prefers-reduced-motion: reduce)").matches) void video.play().catch(() => {});
  };
  const failed = () => showError(Error("本地视频无法播放，请检查扩展文件"));
  if (video.error) failed();
  else if (video.readyState >= video.HAVE_CURRENT_DATA) ready();
  else {
    video.addEventListener("loadeddata",ready,{once:true});
    video.addEventListener("error",failed,{once:true});
  }
}
void start().catch(showError);
