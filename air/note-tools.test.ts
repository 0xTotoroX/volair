// [INPUT] 纯文本样例和现用规则。
// [OUTPUT] 验证 8 条粘贴清理、6 条手动排版、保护区域与精确编辑。
// [POS] bun test air/note-tools.test.ts
// [PROTOCOL] 只使用合成内容，不将用户笔记写进测试。
import { expect, test } from "bun:test";
import { blocks, protectedAt } from "./src/obsidian/markdown-blocks";
import { formatNote, planEdits, sameProperties, transactionEdits } from "./src/obsidian/note-format";
import { cleanPaste } from "./src/obsidian/paste-cleanup";

for (const [name, line, input, expected] of [
  ["接续多层引用", "> > ", "a\n\nb", "a\n> > \n> > b"],
  ["避免重复复选框", "- [ ] ", "- [x] 事项\n- [ ] 另一项", "事项\n- [ ] 另一项"],
  ["避免重复列表符", "* ", "- 项目\n- 下一项", "项目\n- 下一项"],
  ["省略号", "", "甲... 乙. . .", "甲… 乙…"],
  ["合并断词", "", "hy-\nphen co-operate 文-\n字", "hyphen co-operate 文-\n字"],
  ["清理首尾", "", " \n 文字 \n", "文字"],
  ["清除引用残余数字", "", "Title.23 page,2 3.14 [^1]", "Title page 3.14 [^1]"],
  ["压缩多余空行", "", "甲\n\n  \n\n乙", "甲\n\n乙"],
]) test("粘贴 · " + name, () => expect(cleanPaste(input, line)).toBe(expected));

for (const [name, input, expected] of [
  ["压缩属性空行", "---\n\na: 1\n\n\nb: 2\n\n---\n正文", "---\na: 1\nb: 2\n---\n\n正文"],
  ["压缩连续空行", "一\n\n \n\n二", "一\n\n二"],
  ["段落间距", "# 标题\n文字\n文字\n", "# 标题\n\n文字\n\n文字\n"],
  ["列表与任务分组", "- a\n\n- b\n\n- [ ] x\n\n- [x] y", "- a\n- b\n\n- [ ] x\n- [x] y"],
  ["去除链接文字边缘空白", "[ 标题 ](https://a.com) [[文件| 别名 ]] ![ 图 ](image)", "[标题](https://a.com) [[文件|别名]] ![ 图 ](image)"],
  ["行尾保留双空格硬换行", "A  \nB \nC   ", "A  \nB\n\nC"],
]) test("排版 · " + name, () => {
  expect(formatNote(input)).toBe(expected);
  let s = input;
  for (const edit of planEdits(input).reverse()) s = s.slice(0, edit.from) + edit.insert + s.slice(edit.to);
  expect(s).toBe(expected);
  expect(planEdits(expected)).toEqual([]);
});

test("受保护的块不清理空格、链接或标点", () => {
  for (const text of [
    "~~~js\nlet a = '...'   \n\n\n[ x ](y)\n~~~",
    "\x60\x60\x60\n  内容.12   \n\n\n未闭合...",
    "$$\na...   \n\n\nb.2\n$$",
    "|标题| B |\n|---|---|\n| [ x ](url) | ... |   ",
    "    code.1...  \n\n\n    test   ",
    "> \x60\x60\x60js\n> 内容...   \n> \x60\x60\x60",
  ]) {
    expect(formatNote(text)).toBe(text);
    expect(cleanPaste(text, "")).toBe(text);
  }
});

test("保留属性块标量、禁用声明和未闭合属性", () => {
  for (const text of ["---\ntext: |+\n  abc\n\n\n  def\n\n---", "---\ntitle: ...\n\n\nabc  ", "%% linter-disable %%\na\nb"]) {
    expect(formatNote(text)).toEqual(text);
  }
});

test("实时阅览整块提交属性，正文仍逐处替换，结果与预览一致", () => {
  for (const source of ["---\n\na: b\n\n---\n甲\n乙", "---\n\n---\n甲\n乙", "---\na: b\n---\n甲\n乙"]) {
    const result = formatNote(source), edits = transactionEdits(source, result, planEdits(source, result));
    if (source.includes("\n\n")) expect(edits[0].from).toBe(0);
    let actual = source;
    for (const edit of edits.reverse()) actual = actual.slice(0, edit.from) + edit.insert + actual.slice(edit.to);
    expect(actual).toBe(result);
  }
});

test("属性值改变或解析失败时拒绝排版", () => {
  const s = "---\n\na: b\n---\n甲";
  const parse = (value: string) => Bun.YAML.parse(value);
  expect(sameProperties(s, formatNote(s), parse)).toBeTrue();
  expect(sameProperties(s, s.replace("a: b", "a: c"), parse)).toBeFalse();
  expect(sameProperties(s, formatNote(s), () => { throw Error(); })).toBeFalse();
});

test("保护 URL、内联代码和公式，保留被整体替换的标记", () => {
  const text = "https://site.org/a... \x60x... .12\x60 $a.2...$ [a.2...](https://b.7...)";
  expect(cleanPaste("内容 " + text, "")).toBe("内容 " + text);
  expect(cleanPaste("- [x] 新", "- [ ] 旧", "- [ ] 旧")).toBe("- [x] 新");
  expect(cleanPaste("2. 新", "1. ")).toBe("2. 新");
});

test("粘贴处检查已有属性、表格、公式、代码及行内范围", () => {
  const lines = ["---", "a: 1", "---", "", "|a|b|", "|-|-|", "|c|d|", "$$", "x", "$$", "~~~", "abc", "~~~", "a \x60xyz\x60 b"];
  const types = blocks(lines);
  for (const line of [0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]) expect(protectedAt(lines, types, line, 4)).toBeTrue();
  expect(protectedAt(lines, types, 13, 0)).toBeFalse();
});

test("拒绝非空白改写，正确处理中文、表情、多行增删和文件末尾", () => {
  expect(() => planEdits("abc", "abd")).toThrow();
  expect(() => planEdits("abc", "abc\nx")).toThrow();
  for (const source of ["🌿\n一\n二 \n\n\n三\n", "# 标题\n\n\n- [ ] 一\n\n- [ ] 二\n", "\n\n\n段落\n", "", "A\n---\nB"]) {
    let out = source;
    for (const edit of planEdits(source).reverse()) out = out.slice(0, edit.from) + edit.insert + out.slice(edit.to);
    expect(out).toEqual(formatNote(source));
  }
});
