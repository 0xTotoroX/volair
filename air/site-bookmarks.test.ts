import { expect, test } from "bun:test";
import { GROUP_ORDER } from "./src/browser-migration";
import { groupKeys, swapGroups } from "./src/group-order";
import { COLLECTION, isCurrent, readCollection, readSites } from "./src/site-bookmarks";
import { exportCollection, putSite, siteAddress } from "./src/site-edit";

const seed = { lists: [
  { title: "相同", items: [{ name: "Docs", url: "https://example.org/docs" }] },
  { title: "相同", items: [{ name: "Docs", url: "https://example.org/notes" }] },
  { title: "空组", items: [] },
] };

test("旧排序保留同名组，编辑后以快照顺序为准，空组和空清单可回读", () => {
  const values = new Map([[GROUP_ORDER, JSON.stringify(groupKeys(seed.lists).reverse())]]);
  const store = { getItem: (key: string) => values.get(key) ?? null };
  const first = readCollection(store, seed);
  expect(first.bundle.lists).toEqual([...seed.lists].reverse());
  expect(isCurrent(store, first)).toBe(true);
  values.set(GROUP_ORDER, "[]");
  expect(isCurrent(store, first)).toBe(false);
  values.set(COLLECTION, JSON.stringify(first.bundle));
  const edited = readCollection(store, null);
  expect(edited.bundle).toEqual(first.bundle);
  values.set(GROUP_ORDER, "invalid");
  expect(isCurrent(store, edited)).toBe(true);
  values.set(COLLECTION, '{"lists":[]}');
  expect(isCurrent(store, edited)).toBe(false);
  expect(readCollection(store, seed).bundle.lists).toHaveLength(0);
  values.set(COLLECTION, "{");
  expect(() => readCollection(store, seed)).toThrow();
});

test("跨组移动、组内重排和导出均按位置，原始收藏不变", () => {
  const draft = readSites(seed);
  const first = draft.lists[0].items[0];
  putSite(draft, 0, 0, 1, 1, first);
  expect(draft.lists[0].items).toHaveLength(0);
  expect(draft.lists[1].items[1]).toBe(first);
  putSite(draft, 1, 1, 1, 0, first);
  expect(draft.lists[1].items).toEqual([first, seed.lists[1].items[0]]);
  expect(seed.lists[0].items).toHaveLength(1);
  const snapshot = JSON.parse(exportCollection(draft));
  expect(snapshot.groupOrder).toEqual(groupKeys(draft.lists));
  expect(readSites(snapshot)).toEqual(draft);
});

test("编辑时补全域名，只接受网页地址，读取损坏清单不会悄悄删掉条目", () => {
  expect(siteAddress(" example.org/a?x=1#b ")).toBe("https://example.org/a?x=1#b");
  expect(siteAddress("localhost:3456")).toBe("https://localhost:3456/");
  expect(siteAddress("http://127.0.0.1:9090/")).toBe("http://127.0.0.1:9090/");
  for (const input of [" ", "/path", "data:text/html,bad", "javascript:0", "javascript:alert(1)",
    "file:///etc", "https://user@example.org", "https://", "example.org\n.example.com"]) {
    expect(() => siteAddress(input)).toThrow();
  }
  expect(() => readSites({ lists: [...seed.lists, { title: "Bad", items: [{ name: "X", url: "javascript:0" }] }] })).toThrow();
});

test("交换草稿中的两个分组时带上全部网站，不改变首页或第三组", () => {
  const home = readSites(seed);
  const draft = structuredClone(home);
  const [a, b, c] = draft.lists;
  swapGroups(draft, 0, 2);
  expect(draft.lists).toEqual([c, b, a]);
  expect(home).toEqual(seed);
  swapGroups(draft, 0, 0);
  swapGroups(draft, 0, -1);
  swapGroups(draft, 2, 3);
  expect(draft.lists).toEqual([c, b, a]);
  swapGroups(draft, 2, 0);
  expect(draft).toEqual(home);
});
