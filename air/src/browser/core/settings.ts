// [INPUT] 随构建选择的功能、本机浏览器扩展存储和用户的显式操作。
// [OUTPUT] 逐功能校验及写入，未开启的自动功能不注册网站脚本。
// [POS] 弹窗、设置、后台与网页共用，不读写首页收藏。
// [PROTOCOL] 变更字段时检查缺省值、跨窗口和升级测试。
import { speedKeys, validKeys } from "./shortcuts";

declare const AIR_INCLUDED: string[];
export const names = {
  reader: "阅读模式", outline: "网页大纲", speed: "视频倍速", pip: "画中画", "image-preview": "图片预览",
};
export type FeatureID = keyof typeof names;
export type AutoID = "speed" | "image-preview";
export const features = (Object.keys(names) as FeatureID[]).filter(
  id => typeof AIR_INCLUDED === "undefined" || AIR_INCLUDED.includes(id));
export const automatic = features.filter((id): id is AutoID => id === "speed" || id === "image-preview");
export const edgeKey = "air.edge.v1";
export const allSites = ["https://*/*", "http://*/*"];
export const themes = ["system", "light", "dark", "paper"] as const;
export const fonts = ["LXGW Neo ZhiSong Screen", "system", "serif", "sans-serif"] as const;
export const fontLabels = ["霞鹜新致宋 · 屏幕阅读版", "系统字体", "衬线体", "无衬线体"];
export const readerDefaults = {
  font: fonts[0] as string, fontSize: 19, lineHeight: 1.8, width: 760, theme: "system" as typeof themes[number],
};
type SiteSettings = { sites: string[]; excluded: string[] };
type Values = {
  reader: typeof readerDefaults;
  outline: object;
  speed: SiteSettings & { keys: typeof speedKeys };
  pip: object;
  "image-preview": SiteSettings & { requireAlt: boolean };
};
export type Settings = { [K in FeatureID]: Values[K] & {enabled: boolean} };
export type Modify<K extends FeatureID> = (value: Settings[K]) => void;
export const storageKey = (id: FeatureID) => "air.tools." + id + ".v1";

export function sitePattern(input?: string): string | undefined {
  if (!input) return;
  try {
    const url = new URL(input);
    if (/^https?:$/.test(url.protocol) && url.hostname && !url.hostname.includes("*")) {
      return url.protocol + "//" + url.hostname + "/*";
    }
  } catch { /* 不接受浏览器内部页或无效输入。 */ }
}

function siteList(list: unknown, allowAll: boolean): string[] {
  if (!Array.isArray(list)) return [];
  const entries = list.filter((p): p is string => typeof p === "string" && sitePattern(p) === p);
  return allowAll && allSites.every(origin => list.includes(origin)) ? [...allSites] : [...new Set(entries)];
}

export function applies(settings: Settings[AutoID], pattern?: string): boolean {
  return !!pattern && settings.enabled && !settings.excluded.includes(pattern)
    && (settings.sites.includes(pattern) || allSites.every(origin => settings.sites.includes(origin)));
}

function between(value: unknown, min: number, max: number, fallback: number): number {
  return typeof value === "number" && Number.isFinite(value) && value >= min && value <= max ? value : fallback;
}

export function parse<K extends FeatureID>(id: K, value: unknown): Settings[K] {
  const raw = value && typeof value === "object" ? value as Record<string, unknown> : {};
  const result: Record<string, unknown> = {enabled: raw.enabled === true};
  if (id === "reader") Object.assign(result, {
    font: fonts.find(f => f === raw.font) ?? readerDefaults.font,
    fontSize: between(raw.fontSize, 14, 30, readerDefaults.fontSize),
    width: between(raw.width, 520, 960, readerDefaults.width),
    lineHeight: between(raw.lineHeight, 1.4, 2.2, readerDefaults.lineHeight),
    theme: themes.find(t => t === raw.theme) ?? readerDefaults.theme,
  });
  if (id === "speed" || id === "image-preview") {
    result.sites = siteList(raw.sites, true);
    result.excluded = siteList(raw.excluded, false);
    // 浏览器存储回读时可能重排键名，按固定顺序比较三个动作。
    if (id === "speed") {
      const keys = validKeys(raw.keys) ? raw.keys : speedKeys;
      result.keys = {increase:keys.increase, decrease:keys.decrease, reset:keys.reset};
    }
    else result.requireAlt = raw.requireAlt === true;
  }
  return result as Settings[K];
}

export async function read<K extends FeatureID>(id: K): Promise<Settings[K]> {
  const key = storageKey(id);
  return parse(id, (await chrome.storage.local.get(key))[key]);
}

export async function readAll(): Promise<Settings> {
  const storage = await chrome.storage.local.get(features.map(storageKey));
  return Object.fromEntries(features.map(id => [id, parse(id, storage[storageKey(id)])])) as Settings;
}

// 所有写入都在扩展源内完成。每个操作锁内重读，只改自己的字段。
export function update<K extends FeatureID>(id: K, edit: Modify<K>): Promise<Settings[K]> {
  return navigator.locks.request(storageKey(id), async () => {
    const settings = await read(id);
    edit(settings);
    const next = parse(id, settings);
    await chrome.storage.local.set({[storageKey(id)]: next});
    const saved = await read(id);
    if (JSON.stringify(saved) !== JSON.stringify(next)) throw Error("设置已在其他窗口更改，请重试");
    return saved;
  });
}
