// [INPUT] 普通选区、窄窗口、旧插件颜色标记。
// [OUTPUT] 确认位置不越界，换色不叠加，图形层停用和降级不影响按钮。
// [POS] bun test air/selection-tools.test.ts
// [PROTOCOL] 与 selection-tools.ts、toolbar-glass.ts 一起维护。
import { expect, test } from "bun:test";
import { colorEdit, placeToolbar, textBounds } from "./src/obsidian/selection-tools";
import { ToolbarGlass } from "./src/obsidian/toolbar-glass";

test("降低透明度时跳过 GPU，异步初始化期间卸载后不再创建画布", async () => {
  let reduce = true, canvases = 0;
  const frames: Array<() => void> = [];
  const doc = {
    defaultView: { matchMedia: () => ({ matches: reduce }), requestAnimationFrame: (f: () => void) => frames.push(f) },
    createElement() { canvases++; return { setAttribute() {}, getContext: () => null }; },
  };
  const host = { ownerDocument: doc, removeAttribute() {} } as unknown as HTMLElement;
  const glass = new ToolbarGlass();
  glass.show(host, host);
  expect(frames).toHaveLength(0);
  reduce = false;
  glass.show(host, host);
  glass.show(host, host);
  expect(frames).toHaveLength(1);
  glass.destroy();
  frames.pop()!();
  await Promise.resolve();
  expect(canvases).toBe(0);
  glass.show(host, host);
  frames.pop()!();
  await Promise.resolve();
  await Promise.resolve();
  glass.show(host, host);
  expect(canvases).toBe(1);
  expect(frames).toHaveLength(0);
  glass.destroy();
});

const pane = { left: 100, top: 40, right: 800, bottom: 700 };
const line = { left: 200, top: 240, right: 340, bottom: 264 };

test("选区上方居中，顶端放到下方，两边限制在当前分栏", () => {
  expect(placeToolbar(pane, line, 320, 38)).toEqual({ left: 110, top: 194 });
  const first = { ...line, left: 104, top: 50, bottom: 72 };
  expect(placeToolbar(pane, first, 320, 38)).toEqual({ left: 100, top: 80 });
  const right = { ...line, left: 748, right: 798 };
  expect(placeToolbar(pane, right, 320, 38)).toEqual({ left: 480, top: 194 });
});

test("跨行选区按文字覆盖范围居中，反选位置相同，忽略空白光标", () => {
  const boxes = [
    { left: 490, right: 650, top: 180, bottom: 202 },
    { left: 110, right: 660, top: 204, bottom: 224 },
    { left: 110, right: 150, top: 230, bottom: 252 },
    { left: 700, right: 700, top: 260, bottom: 280 },
  ];
  const area = textBounds(boxes)!;
  expect(textBounds(boxes.reverse())).toEqual(area);
  expect(placeToolbar(pane, area, 350, 42)).toEqual({ left: 210, top: 130 });
  expect(textBounds([])).toBeNull();
});

test("多行、窄栏和滚动屏外选区不遮住正文", () => {
  expect(placeToolbar(pane, { ...line, bottom: 620 }, 300, 70)?.top).toBe(162);
  expect(placeToolbar(pane, { ...line, top: 42, bottom: 685 }, 300, 38)).toBeNull();
  expect(placeToolbar(pane, line, 720, 38)).toBeNull();
  expect(placeToolbar(pane, { ...line, top: 0, bottom: 10 }, 320, 38)).toBeNull();
});

test("旧版颜色标记可直接替换、还原，选区保持正文且不影响相邻文字", () => {
  const old = '前<font color="#ffaa00">🌲蓝</font>后';
  const start = old.indexOf("🌲");
  const blue = colorEdit(old, start, start + 3, "#417FE2")!;
  const text = old.slice(0, blue.from) + blue.insert + old.slice(blue.to);
  expect(text).toBe('前<font color="#417FE2">🌲蓝</font>后');
  expect(text.slice(blue.start, blue.end)).toBe("🌲蓝");
  expect(colorEdit(text, blue.start, blue.end, null)).toEqual(colorEdit(text, 1, text.length - 1, null));
  expect(colorEdit(text, blue.start, blue.end, null)?.insert).toBe("🌲蓝");
});

test("不覆盖跨行、空选区或不完整标记", () => {
  expect(colorEdit("有效", 0, 2, "#417FE2")?.insert).toBe('<font color="#417FE2">有效</font>');
  expect(colorEdit("有效", 1, 1, "#417FE2")).toBeNull();
  expect(colorEdit("有效", 0, 2, null)).toBeNull();
  expect(colorEdit("多\n行", 0, 3, "#417FE2")).toBeNull();
  expect(colorEdit("a</font>", 0, 8, "#417FE2")).toBeNull();
});
