// [INPUT] 图片片段、段落范围和用户手势。
// [OUTPUT] 验证缩放不会误改图注、代码、其他引用和链接目标。
// [POS] bun test air/image-size.test.ts
// [PROTOCOL] 与 src/obsidian/image-size.ts 同步。
import { expect, test } from "bun:test";
import { activeWheel, advance, applyEdits, matchesImage, readingOffset, sizeEdit, zoomOptions } from "./src/obsidian/image-size";

const zoom = zoomOptions({});
test("同一行的两个表格图片按单元格序号定位，保留转义符", () => {
  const pic = "![[a.svg\\|100]]";
  const table = ["| A | B |","|---|---|","| " + pic + " | " + pic + " |"].join("\n");
  const at = readingOffset(table, 0, 2, 1, 2);
  expect(matchesImage(table, at, "a.svg")).toBeTrue();
  expect(apply(table, -1, at, 860, true)).toEqual(table.slice(0, at) + "![[a.svg\\|125]] |");
});
test("切换编辑与阅读后用当前原文核实引用，拒绝过期目标", () => {
  expect(matchesImage("![[附件/a.png|275]]", 0, "附件/a.png")).toBeTrue();
  expect(matchesImage("![图|250](a%20b.png)", 0, "a b.png")).toBeTrue();
  expect(matchesImage("![[b.png|200]]", 0, "a.png")).toBeFalse();
});
test("连续滚动合并步进，保留混合换行，同时编辑则取消写入", () => {
  const original = "A\r\n![[a.svg]]\n![[b.svg|95]]\r\n";
  const snapshot = original.replace(/\r\n/g, "\n");
  const first = snapshot.indexOf("!");
  const second = snapshot.lastIndexOf("!");
  let a = advance(snapshot, first, 800, -1, zoom, false)!;
  for (let i = 0; i < 3; i++) a = advance(snapshot, first, 800, -1, zoom, false, a)!;
  const b = advance(snapshot, second, 300, -1, zoom, false)!;
  expect(applyEdits(original, snapshot, [a,b])).toBe("A\r\n![[a.svg|575]]\n![[b.svg|120]]\r\n");
  expect(applyEdits(original + "new", snapshot, [a])).toBeNull();
});
function apply(source: string, delta: number, start = 0, width = 1000, table = false) {
  const edit = sizeEdit(source, start, width, delta, zoom, table);
  return edit ? source.slice(0, edit.from) + edit.insert + source.slice(edit.to) : source;
}

test("旧的左 Control 和滚轮步长，忽略普通滚动、横向和焦点丢失", () => {
  const e = { ctrlKey: true, shiftKey: false, altKey: false, deltaY: -1 };
  expect(activeWheel(zoom, "ControlLeft", e)).toBeTrue();
  expect(activeWheel(zoom, "ControlRight", e)).toBeFalse();
  expect(activeWheel(zoom, null, e)).toBeFalse();
  expect(activeWheel(zoom, "ControlLeft", { ...e, ctrlKey: false })).toBeFalse();
  expect(activeWheel(zoom, "ControlLeft", { ...e, deltaY: 0 })).toBeFalse();
  expect(zoomOptions({ stepSize: -3, initialSize: NaN, modifierKey: "bad" })).toEqual(zoom);
});

test("未标宽度的图片首步不超过 500，也不放大小图", () => {
  expect(apply("![[附件/图 1.png]]", 1)).toBe("![[附件/图 1.png|500]]");
  expect(apply("![](photo.jpg)", -1, 0, 120)).toBe("![|120](photo.jpg)");
  expect(apply("![示例](a%20b.png)", -1, 0, 0)).toBe("![示例|500](a%20b.png)");
});

test("网络地址、尺寸比例、表格分隔符和小尺寸下限", () => {
  const suffix = "](https://example.org/a_(b).jpg?day=1 \"title\")";
  expect(apply("![图|225" + suffix, 1)).toEqual("![图|200" + suffix);
  expect(apply("![[x.svg|右侧|200x80]]", -1)).toBe("![[x.svg|右侧|225x90]]");
  expect(apply("![[x.svg]]", -1, 0, 800, true)).toBe("![[x.svg\\|500]]");
  expect(apply("![[x.svg\\|200]]", -1)).toBe("![[x.svg\\|225]]");
  expect(apply("![25](x.png)", 1)).toBe("![25](x.png)");
});

test("同一张图出现在元数据、正文和代码时，只改选中的那一个", () => {
  const img = "![[图.png|200]]";
  const text = "---\ncover: " + img + "\n---\n" + img + " \x60" + img + "\x60 " + img;
  const target = readingOffset(text, 3, 3, 1, 2);
  expect(target).toBe(text.lastIndexOf(img));
  expect(apply(text, -1, target)).toBe(text.slice(0, target) + "![[图.png|225]]");
  expect(readingOffset(text, 3, 3, 1, 3)).toBe(-1);
  expect(apply(text, 1, -1)).toBe(text);
  expect(apply("![缺少链接] 仅有文字", 1)).toBe("![缺少链接] 仅有文字");
});
