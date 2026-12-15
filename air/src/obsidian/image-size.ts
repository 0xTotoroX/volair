// [INPUT] 命中的 Markdown 图片位置、滚轮方向和尺寸偏好。
// [OUTPUT] 仅替换该图片的尺寸片段，无法定位时保持原文。
// [POS] 无宿主依赖的缩放规则。
// [PROTOCOL] 覆盖重复引用、图注、表格、网络图片和代码示例。
export const keys = {
  ControlLeft: "左 Control", ControlRight: "右 Control", AltLeft: "左 Option / Alt",
  AltRight: "右 Option / Alt", ShiftLeft: "左 Shift", ShiftRight: "右 Shift",
};
export type Zoom = { modifierKey: keyof typeof keys; stepSize: number; initialSize: number };

export function zoomOptions(input: unknown): Zoom {
  const value = (input ?? {}) as Partial<Zoom>;
  const positive = (v: unknown, fallback: number) =>
    typeof v === "number" && Number.isSafeInteger(v) && v > 0 && v <= 10000 ? v : fallback;
  return {
    modifierKey: value.modifierKey && Object.hasOwn(keys, value.modifierKey) ? value.modifierKey : "ControlLeft",
    stepSize: positive(value.stepSize, 25),
    initialSize: positive(value.initialSize, 500),
  };
}

export function activeWheel(options: Zoom, held: string | null,
  e: Pick<WheelEvent, "ctrlKey" | "altKey" | "shiftKey" | "deltaY">): boolean {
  if (!e.deltaY || held !== options.modifierKey) return false;
  return held.startsWith("Control") ? e.ctrlKey : held.startsWith("Alt") ? e.altKey : e.shiftKey;
}

export interface Edit { from: number; to: number; insert: string }

// 渲染器的段落快照可能晚于刚切换的编辑器。仅在目标仍指向同一引用时继续。
export function matchesImage(text: string, start: number, src: string): boolean {
  if (start < 0 || !src) return false;
  const line = text.slice(start).split("\n", 1)[0];
  const link = /^!\[\[([^|\]]+)/.exec(line)?.[1]?.replace(/\\$/, "") ??
    /^!\[(?:\\.|[^\]\\])*\]\((?:<([^>]+)>|(.+)\))/.exec(line)?.slice(1).find(Boolean);
  if (!link) return false;
  const same = (left: string, right: string) => left === right ||
    left.startsWith(right + ' "') || left.startsWith(right + " '");
  if (same(link, src)) return true;
  try { return same(decodeURI(link), decodeURI(src)); } catch { return false; }
}

// 新增宽度时第一次写入分隔符，后续步进只更新数字，位置始终相对未改写的原文。
export function advance(text: string, start: number, width: number, delta: number, options: Zoom,
  inTable: boolean, last?: Edit): Edit | null {
  const source = last ? text.slice(0, last.from) + last.insert + text.slice(last.to) : text;
  const next = sizeEdit(source, start, width, delta, options, inTable);
  if (!last || !next) return next;
  return { ...last, insert: source.slice(last.from, next.from) + next.insert };
}

export function applyEdits(current: string, snapshot: string, edits: Iterable<Edit>): string | null {
  if (current.replace(/\r\n/g, "\n") !== snapshot) return null;
  const offset = (pos: number) => {
    if (current.length === snapshot.length) return pos;
    let index = 0;
    for (let i = 0; i < pos; i++) index += current.startsWith("\r\n", index) ? 2 : 1;
    return index;
  };
  let output = current;
  for (const e of [...edits].sort((a, b) => b.from - a.from)) {
    output = output.slice(0, offset(e.from)) + e.insert + output.slice(offset(e.to));
  }
  return output;
}

export function sizeEdit(text: string, start: number, naturalWidth: number, delta: number,
  options: Zoom, inTable = false): Edit | null {
  if (start < 0 || !delta || !text.startsWith("![", start)) return null;
  const lineEnd = text.indexOf("\n", start);
  const token = text.slice(start, lineEnd < 0 ? undefined : lineEnd);
  const wiki = token.startsWith("![[");
  const match = wiki ? /^!\[\[([^\]\r\n]+)\]\]/.exec(token) : /^!\[((?:\\.|[^\]\\])*)\]\([^\r\n]+\)/.exec(token);
  if (!match) return null;
  const label = match[1];
  const end = start + (wiki ? 3 : 2) + label.length;
  const size = (wiki ? /\|(\d+)(?:x(\d+))?$/ : /(?:^|\|)(\d+)(?:x(\d+))?$/).exec(label);
  if (!size) {
    const width = Math.min(naturalWidth || options.initialSize, options.initialSize);
    return { from: end, to: end, insert: (inTable ? "\\|" : "|") + width };
  }
  const old = Number(size[1]);
  if (!Number.isSafeInteger(old) || old < 1) return null;
  const width = delta < 0 ? old + options.stepSize : old > options.stepSize ? old - options.stepSize : old;
  const height = size[2] ? "x" + Math.max(1, Math.round(Number(size[2]) * width / old)) : "";
  const from = end - size[1].length - (size[2] ? size[2].length + 1 : 0);
  return { from, to: end, insert: width + height };
}

// 阅读视图按实际渲染段落和图片序号匹配，避免误改同名图片或 Markdown 示例。
export function readingOffset(text: string, first: number, last: number, index: number, count: number): number {
  if (index < 0 || count < 1 || first < 0 || last < first) return -1;
  const lines = text.split("\n");
  if (first >= lines.length) return -1;
  let base = 0;
  for (let i = 0; i < first; i++) base += lines[i].length + 1;
  const candidates: number[] = [];
  for (const line of lines.slice(first, last + 1)) {
    const masked = line.replace(/(\x60+).*?\1/g, value => " ".repeat(value.length));
    for (const item of masked.matchAll(/(?<!\\)!\[(?:\[[^\]]+\]\]|(?:\\.|[^\]\\])*\]\()/g)) {
      candidates.push(base + item.index!);
    }
    base += line.length + 1;
  }
  return candidates.length === count ? candidates[index] ?? -1 : -1;
}
