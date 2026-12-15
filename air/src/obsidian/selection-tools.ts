// [INPUT] 编辑区可见边界、选区坐标和当前行内文本。
// [OUTPUT] 浮层坐标与单次可撤销的颜色替换。
// [POS] 不依赖 Obsidian 的选区工具规则。
// [PROTOCOL] 兼容既有 font 标记，无法安全更改时不写入。
type Rect = Pick<DOMRect, "left" | "right" | "top" | "bottom">;

export function textBounds(fragments: Iterable<Rect>): Rect | null {
  let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
  for (const r of fragments) {
    if (r.right <= r.left || r.bottom <= r.top) continue;
    left = Math.min(left, r.left);
    top = Math.min(top, r.top);
    right = Math.max(right, r.right);
    bottom = Math.max(bottom, r.bottom);
  }
  return left < right ? { left, top, right, bottom } : null;
}

export function placeToolbar(pane: Rect, selection: Rect, width: number, height: number) {
  const gap = 8;
  if (selection.bottom <= pane.top || selection.top >= pane.bottom ||
      selection.right <= pane.left || selection.left >= pane.right || width > pane.right - pane.left ||
      height > pane.bottom - pane.top) return null;
  const center = (Math.max(pane.left, selection.left) + Math.min(pane.right, selection.right)) / 2;
  const left = Math.max(pane.left, Math.min(center - width / 2, pane.right - width));
  const above = selection.top - gap - height;
  const below = selection.bottom + gap;
  const top = above >= pane.top ? above : below + height <= pane.bottom ? below : null;
  if (top === null) return null;
  return { left: Math.round(left), top: Math.round(top) };
}

export function colorEdit(line: string, from: number, to: number, color: string | null) {
  if (from < 0 || from >= to || to > line.length || /[\r\n]/.test(line)) return null;
  if (color && !/^#[0-9a-f]{6}$/i.test(color)) return null;
  let content = line.slice(from, to);
  const inside = /^<font color=["']#[\da-f]{6}["']>(.+)<\/font>$/i.exec(content);
  const before = /<font color=["']#[\da-f]{6}["']>$/i.exec(line.slice(0, from));
  if (inside) {
    content = inside[1];
  } else if (before && line.slice(to, to + 7).toLowerCase() === "</font>") {
    from -= before[0].length;
    to += 7;
  } else if (!color) {
    return null;
  }
  if (!content.trim() || /<\/?font\b/i.test(content)) return null;
  const prefix = color ? '<font color="' + color + '">' : "";
  const insert = prefix + content + (color ? "</font>" : "");
  const start = from + prefix.length;
  return { from, to, insert, start, end: start + content.length };
}
