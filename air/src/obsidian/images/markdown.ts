// [INPUT] Markdown 快照、候选目标与下载路径。
// [OUTPUT] 带原文位置的独立图片和仅修改该引用的编辑。
// [POS] 预览和写入共用，保留表格分隔符、尺寸、标题及换行。
// [PROTOCOL] 不猜测引用式、HTML、锚点或不完整的目标。
import { blocks } from "../markdown-blocks";
import type { Edit } from "../image-size";

export type ImageRef = { from: number; to: number; row: number; source: string; remote: boolean;
  before: string; after: string };
const token = /!\[\[([^\[\]|\\]+?)((?:\\?\|[^\[\]]*)?)\]\]|!\[((?:\\.|[^\[\]\\])*)\]\((?:<([^<>]+)>|((?:\\[()]|[^()\\\s<>]|\([^()\\\s<>]*\))+))((?:\s+(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'))?\s*)\)/g;

function candidate(raw: string): { source: string; remote: boolean } | undefined {
  if (!raw || raw.length > 4096 || /[\x00-\x1f\x7f\\#\u202a-\u202e\u2066-\u2069]/.test(raw)) return;
  if (/^https:\/\//i.test(raw)) {
    if (!/^https:\/\/[a-z0-9.-]+\//i.test(raw) || /[\s"<>|]/.test(raw)) return;
    try {
      const url = new URL(raw);
      if (!/^[a-z0-9.-]+\.[a-z]{2,}$/i.test(url.hostname) || /\.(local|internal|localhost|lan|home)$/i.test(url.hostname)) return;
      return { source: url.href, remote: true };
    } catch { return; }
  }
  try {
    const source = decodeURIComponent(raw);
    if (source.startsWith("/") || /[:#?\\|\x00-\x1f]/.test(source) || !/\.(png|jpe?g|gif|webp|svg)$/i.test(source)) return;
    return { source, remote: false };
  } catch { return; }
}

export function scan(text: string): ImageRef[] {
  const lines = text.split("\n");
  // 保留块保护，单独扫描表格，不让表格里的转义宽度切开单元格。
  const kinds = blocks(lines.map(line => line.replaceAll("|", "·")));
  const refs: ImageRef[] = [];
  let offset = 0, closing = "";
  for (const [index, line] of lines.entries()) {
    const base = offset;
    offset += line.length + 1;
    if (kinds[index] !== "text" || /^(?:\s*>\s?)*(?: {4}|\t)/.test(line)) continue;
    const masks: [number, number][] = [];
    // 链接标题、标签属性和公式内的图片示例并非独立引用。
    for (const match of line.matchAll(/<[^<>]*>|\]\((?:[^()\n]|\([^()\n]*\))*\)|\$[^$\n]+\$/g)) {
      if (match[0].includes("![")) masks.push([match.index,match.index + match[0].length]);
    }
    for (let i = 0; i < line.length;) {
      if (closing) {
        const end = line.indexOf(closing, i);
        const next = end < 0 ? line.length : end + closing.length;
        masks.push([i, next]);
        if (end >= 0) closing = "";
        i = next;
        continue;
      }
      if (line[i] === "\\") { i += 2; continue; }
      const open = /^(?:\x60+|%%|<!--|\$\$|<(?:pre|code|script|style|textarea)\b)/i.exec(line.slice(i))?.[0];
      if (!open) { i++; continue; }
      closing = open === "<!--" ? "-->" : open.startsWith("<") ? "</" + open.slice(1) + ">" : open;
      masks.push([i, i + open.length]);
      i += open.length;
    }
    for (const match of line.matchAll(token)) {
      const [whole, wiki, suffix, label, angled, plain, title] = match;
      const start = match.index, end = start + whole.length;
      if (line[start - 1] === "\\" || masks.some(([a,b]) => a < end && b > start)) continue;
      const image = candidate(wiki ?? angled ?? plain.replace(/\\([()])/g, "$1"));
      if (!image || (wiki && image.remote)) continue;
      const alt = wiki ? (/^\\?\|\d+(?:x\d+)?$/.test(suffix) ? suffix : suffix.replace(/^\\?\|/, "")) : label;
      const before = "![" + alt + "](" + (angled ? "<" : "");
      const after = (angled ? ">" : "") + (title ?? "") + ")";
      refs.push({ ...image, row:index + 1, from:base + start, to:base + end, before, after });
    }
  }
  return refs;
}

export function rewrite(ref: ImageRef, destination: string): Edit {
  return { from:ref.from, to:ref.to, insert:ref.before + destination + ref.after };
}
