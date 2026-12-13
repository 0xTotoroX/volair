import { test, expect } from "bun:test";
import { catalog, segment, type Entry } from "./src/atlas/catalog";

function fixture() {
  const root: Entry = { name: "library", path: "/", parent: null, children: [] };
  const entries = new Set([root]);
  const ignored = new Set<Entry>();
  function add(parent: Entry, name: string, file = false) {
    const node: Entry = {
      path: (parent === root ? "" : parent.path + "/") + name,
      name,
      parent,
      children: file ? undefined : [],
    };
    parent.children!.push(node);
    entries.add(node);
    return node;
  }
  const fresh = () =>
    catalog({
      root,
      roots: () => root.children!.filter((e) => e.children).reverse(),
      entries: () => Array.from(entries),
      exists: (e) => entries.has(e),
      exclude: (e) => ignored.has(e),
      private: (p) => p === "personal" || p.startsWith("personal/"),
      title: (e) => e.name,
      heading: (e) => (e.name === "2.md" ? "unique heading" : ""),
    });
  return { root, entries, ignored, add, fresh };
}
test("顺序来自首页配置，计数只含可见直属项，搜索同样受父目录排除规则保护", () => {
  const { root, add, ignored, fresh } = fixture();
  const first = add(root, "a"),
    next = add(root, "b");
  add(first, "10.md", true);
  add(first, "2.md", true);
  const skip = add(first, "hidden");
  ignored.add(skip);
  add(skip, "secret.md", true);
  const c = fresh();
  expect(c.groups.map((e) => e.entry)).toEqual([next, first]);
  expect(c.groups[1].count).toBe(2);
  expect(c.groups[1].kids?.map((e) => e.title)).toEqual(["2.md", "10.md"]);
  expect(c.search("hidden")).toHaveLength(0);
  expect(c.search("secret")).toHaveLength(0);
  expect(c.search("heading")[0].entry.name).toBe("2.md");
});
test("私密目录可进入，全文库搜索不返回私密标题", () => {
  const { root, add, fresh } = fixture();
  const personal = add(root, "personal");
  const item = add(personal, "entry.md", true);
  const c = fresh();
  expect(c.groups[0].count).toBe(1);
  expect(c.search("entry", root)).toHaveLength(0);
  expect(c.search("entry", personal)[0].entry).toBe(item);
});
test("同名文件按路径定位，支持根文件和超过四个分区", () => {
  const { root, add, fresh } = fixture();
  const top = add(root, "readme.md", true);
  for (let i = 0; i < 6; i++) add(add(root, "group" + i), "readme.md", true);
  const c = fresh();
  expect(c.search("readme")).toHaveLength(7);
  expect(c.search("group5/readme")[0].entry.path).toBe("group5/readme.md");
  expect(c.locate(top)?.parent).toBe(c.vault);
});
test("深层定位复用祖先，每级自动翻到命中的页", () => {
  const { root, add, fresh } = fixture();
  let folder = add(root, "group");
  for (let i = 0; i < 25; i++) {
    for (let j = 0; j < 22; j++) add(folder, "a" + j);
    folder = add(folder, "z");
  }
  const c = fresh();
  let match = c.locate(folder)!;
  expect(match.depth).toBe(26);
  while (match.depth > 1) {
    const part = segment(match.parent!.kids!, match);
    expect(part.page).toBe(2);
    expect(part.entries.includes(match)).toBe(true);
    match = match.parent!;
  }
  expect(match).toBe(c.groups[0]);
});
test("移动沿用文件身份，删除后不跳转，条目减少时页码自动收回", () => {
  const { root, add, entries, fresh } = fixture();
  const a = add(root, "one");
  const c = fresh();
  a.path = a.name = "two";
  expect(fresh().locate(a)?.title).toBe("two");
  entries.delete(a);
  expect(c.accepts(a)).toBe(false);
  expect(segment(Array.from({ length: 12 }), undefined, 3).page).toBe(1);
  expect(segment([], undefined, 5).page).toBe(0);
});
