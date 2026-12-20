// [INPUT] 当前浏览器标签、指定网页动作与目标文档标识。
// [OUTPUT] 向选中的文档派发动作。媒体入口不等网页加载结束，进入阅读时按需装载大纲。
// [POS] 工具栏和浏览器命令共用，不常驻采集标签或网页数据。
// [PROTOCOL] 注入方法在目标文档序列化运行，不引用调用方闭包。
import { read, readAll, type FeatureID } from "./settings";
import type { Command, VideoState } from "./page";

export type Snapshot = {
  documentId: string;
  reader: boolean;
  outline: boolean;
  "image-preview": boolean;
  keys: boolean;
  panel: boolean;
  video?: VideoState & {documentId:string};
};
const notAccessible = "请在允许扩展访问的普通网页上使用";

export async function snapshot(tabId:number, media:boolean, sourceDocument?:string, automaticOnly = false): Promise<Snapshot> {
  try {
    if (media && !automaticOnly) {
      // 未获跨域框架访问权时，至少可以检测当前主文档。
      await chrome.scripting.executeScript({target: {tabId, allFrames:true}, injectImmediately:true, files:["video.js"]})
        .catch(() => chrome.scripting.executeScript({target:{tabId}, injectImmediately:true, files:["video.js"]}));
    }
    const options = {
      injectImmediately:true,
      func: (withVideo:boolean, onlyKeys:boolean, badge:boolean) => {
        const host = globalThis.__volairAir;
        const active = host?.active;
        const inspect = withVideo && (!onlyKeys || active?.keys);
        return {
          reader: !!active?.reader, outline: !!active?.outline,
          "image-preview": !!active?.["image-preview"], keys: !!active?.keys, panel: !!active?.panel,
          video: !inspect ? null : badge ? host?.badgeVideo?.() : host?.video?.(),
        };
      },
      args: [media, automaticOnly || !!sourceDocument, automaticOnly] as [boolean, boolean, boolean],
    };
    const mainFrame = () => chrome.scripting.executeScript({target:{tabId}, ...options});
    const frames = media
      ? await chrome.scripting.executeScript({target:{tabId, allFrames:true}, ...options}).catch(mainFrame)
      : await mainFrame();
    if (sourceDocument && !frames.some(frame => frame.documentId === sourceDocument && frame.result?.keys)) {
      throw Error("按键来源已离开");
    }
    const main = frames.find(frame => frame.frameId === 0);
    if (!main?.documentId || !main.result) throw Error(notAccessible);
    const {reader, outline, keys, panel, "image-preview": image} = main.result;
    const result: Snapshot = {documentId:main.documentId, reader, outline, keys, panel, "image-preview":image};
    for (const frame of frames) {
      const video = frame.result?.video;
      if (frame.documentId && video && video.score > (result.video?.score ?? 1)) {
        result.video = {...video, documentId:frame.documentId};
      }
    }
    return result;
  } catch {
    throw Error(notAccessible);
  }
}

export async function runCommand(
  tabId:number, state:Snapshot, id:FeatureID, action:Command = "toggle",
  options:{fromKey?:boolean; selectedDocument?:string} = {},
): Promise<number | void> {
  const media = id === "pip" || id === "speed";
  const documentId = media ? options.selectedDocument ?? state.video?.documentId : state.documentId;
  if (!documentId) throw Error("未找到可用的视频");
  const opening = id === "reader" && !state.reader;
  const settings = opening ? await readAll() : undefined;
  if (!(settings?.[id] ?? await read(id)).enabled) throw Error("请先在设置中开启该功能");
  const target = {tabId, documentIds:[documentId]};
  const stale = "网页已切换，请重新打开 Air";
  const files = [id + ".js"];
  if (settings?.outline?.enabled && !state.outline) files.push("outline.js");
  const injected = await chrome.scripting.executeScript({target, files, injectImmediately:media}).catch(() => []);
  if (!injected.some(frame => frame.documentId === documentId)) throw Error(stale);
  const [result] = await chrome.scripting.executeScript({
    target, injectImmediately:media,
    func: async (key:FeatureID, value:Command, requireKeys:boolean) => {
      const air = globalThis.__volairAir;
      const execute = air?.commands[key];
      if (!execute || requireKeys && !air?.active.keys) return "本页未启用此操作";
      try { return (await execute(value)) ?? ""; }
      catch (error) { return error instanceof Error ? error.message : "无法完成操作"; }
    },
    args:[id, action, !!options.fromKey],
  }).catch(() => []);
  if (typeof result?.result === "number") return result.result;
  if (result?.result !== "") throw Error(result?.result || stale);
}
