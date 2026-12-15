// [INPUT] 合成目录、内存宿主与独立的临时写入标记。
// [OUTPUT] 目录、隐私、多选、排序、文件保护和链接等待的回归用例。
// [POS] 不加载 Obsidian，不访问用户库。
// [PROTOCOL] 用真实 VaultGuard 验证中断、排队与同步交接。
import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import type { Library } from "./src/obsidian/library";
import { capture, changeFiles } from "./src/obsidian/navigation/changes";
import { directory, excerpt, initialBranches, recent, reorder, Selection, sorted } from "./src/obsidian/navigation/model";
import { VaultGuard } from "./src/obsidian/vault-guard";
import { privatePath } from "./src/obsidian/orbit-data";

function fixture() {
  const files = new Map<string, any>();
  const hidden = new Set<string>();
  const listeners = new Set<(file: { path: string }) => void>();
  const writes: string[] = [], reads: string[] = [];
  const life = { active: true };
  const dir = join(import.meta.dir, "../artifacts");
  mkdirSync(dir, { recursive: true });
  const store = mkdtempSync(join(dir, "air-navigation-"));
  const guard = new VaultGuard(() => store, store);
  function add(path: string, folder = false) {
    const name = path.split("/").pop()!;
    const parent = files.get(path.substring(0, path.lastIndexOf("/")) || "/") ?? null;
    const item: any = { path, name, parent, ...(folder ? { children: [], isRoot: () => !parent }
      : { basename: name.replace(/\.md$/, ""), extension: name.split(".").pop(), stat: { mtime: files.size, ctime: files.size } }) };
    files.set(path, item);
    parent?.children.push(item);
    return item;
  }
  function remove(item: any) {
    files.delete(item.path);
    item.parent.children = item.parent.children.filter((x: any) => x !== item);
  }
  const root = add("/", true);
  const record = (action: string) => {
    expect(guard.state()).toBe("busy");
    writes.push(action);
  };
  const vault = {
    getRoot: () => root, getAllLoadedFiles: () => [...files.values()],
    getAbstractFileByPath: (path: string) => files.get(path) ?? null,
    adapter: {
      exists: async (path: string) => files.has(path),
      list: async (path: string) => ({ files: files.get(path).children.map((e: any) => e.path), folders: [] }),
    },
    cachedRead: async (item: any) => { reads.push(item.path); return "---\nx: y\n---\n# 预览正文"; },
    on: (_: string, listener: (file: { path: string }) => void) => { listeners.add(listener); return listener; },
    offref: (listener: (file: { path: string }) => void) => listeners.delete(listener),
    create: async (path: string) => { record("note"); return add(path); },
    createFolder: async (path: string) => { record("folder"); return add(path, true); },
    trash: async (item: any, system: boolean) => { expect(system).toBe(false); record("trash"); remove(item); },
  };
  const fileManager = {
    async renameFile(item: any, to: string) {
      record("rename");
      remove(item);
      item.path = to;
      item.name = to.split("/").pop();
      item.parent = files.get(to.substring(0, to.lastIndexOf("/")) || "/");
      item.parent.children.push(item);
      files.set(to, item);
      listeners.forEach(f => f(item));
    },
  };
  const ctx = {
    app: { vault, fileManager, workspace: { getLastOpenFiles: () => [...files.keys()] },
      metadataCache: { getFileCache: () => ({ headings: [{ heading: "索引标题" }], tags: [{ tag: "#测试" }] }) } },
    guard, editorsClean: async () => true,
    privacy: (path: string) => [...hidden].some(x => path === x || path.startsWith(x + "/"))
      ? "ignored" : privatePath(path, []) ? "private" : "normal",
  } as unknown as Library;
  return { ctx, vault, root, add, remove, writes, reads, life, files, hidden, listeners, fileManager,
    [Symbol.dispose]() { rmSync(store, { recursive: true, force: true }); } };
}

test("8 层、174 条连续目录、数字名称与时间排序、跨目录同名定位", () => {
  using f = fixture();
  let path = "", parent = f.root;
  for (let i = 1; i <= 8; i++) {
    path = path ? path + "/层" + i : "层1";
    parent = f.add(path, true);
  }
  const items = Array.from({ length: 174 }, (_, i) => f.add(path + "/摘录 " + (i + 1) + ".md"));
  const other = f.add("摘录 1.md"), data = directory(f.ctx);
  expect(data.children(parent)).toEqual(items);
  expect(sorted(items, "mtime", [])[0]).toBe(items[173]);
  expect(sorted(items, "reverse", [])[1]).toBe(items[172]);
  expect(data.search("摘录 1").slice(0, 2)).toEqual([other, items[0]]);
  expect(data.search("索引标题").length).toBe(12);
  expect(f.reads).toEqual([]);
});

test("隐藏、私密、最近五篇及等待后撤回预览", async () => {
  using f = fixture();
  const secret = f.add("账号", true), file = f.add("账号/手记.md");
  f.add("隐藏", true);
  const ignored = f.add("隐藏/手记.md");
  f.hidden.add("隐藏");
  const normal = f.add("手记.md");
  for (let i = 0; i < 7; i++) f.add(i + ".md");
  const data = directory(f.ctx);
  expect(data.children(secret)).toEqual([file]);
  expect(data.search("手记")).toEqual([normal]);
  expect(recent(f.ctx).map(e => e.path)).toEqual(["手记.md", "0.md", "1.md", "2.md", "3.md"]);
  for (const blocked of [file, ignored, f.add("演示.pdf")]) expect(await excerpt(f.ctx, blocked)).toBeUndefined();
  expect(f.reads).toEqual([]);
  expect(await excerpt(f.ctx, normal)).toEqual({ body: "预览正文", tags: ["#测试"] });
  const pending = excerpt(f.ctx, normal);
  f.hidden.add(normal.path);
  expect(await pending).toBeUndefined();
});

test("键盘范围、离散多选和多项拖动排序保留原序", () => {
  using f = fixture();
  const items = ["a", "b", "c", "d", "e"].map(x => f.add(x));
  const s = new Selection();
  s.choose(items, items[3]);
  s.choose(items, items[1], true);
  s.choose(items, items[2], false, true);
  expect([...s.items]).toEqual([items[1], items[3]]);
  const order = reorder(items, [...s.items].reverse(), items[4], true);
  expect(order).toEqual(["a", "c", "e", "b", "d"]);
  expect(sorted(items, "name", order).map(i => i.name)).toEqual(order!);
  s.reset([items[1]]);
  expect(s.items.size).toBe(1);
});

test("新建、改名、批量移动、库内回收站和同步等待链接更新", async () => {
  using f = fixture();
  const run = (change: Parameters<typeof changeFiles>[2]) => changeFiles(f.ctx, f.life, change);
  const parent = capture(f.root);
  await run({ kind: "folder", parent, name: "项目" });
  await run({ kind: "note", parent, name: "摘录" });
  const note = f.files.get("摘录.md"), folder = f.files.get("项目");
  await run({ kind: "rename", source: capture(note), name: "新名" });
  const another = f.add("另一项", true);
  const move = run({ kind: "move", sources: [capture(note), capture(another)], parent: capture(folder) });
  let saved = false;
  setTimeout(() => { f.listeners.forEach(fn => fn(note)); saved = true; }, 650);
  const git = f.ctx.guard.run("git", f.life, async () => {
    expect(saved).toBe(true);
    expect(f.listeners.size).toBe(0);
    expect(f.files.get("项目/新名.md")).toBe(note);
    expect(f.files.get("项目/另一项")).toBe(another);
  });
  await Promise.all([move, git]);
  await run({ kind: "trash", sources: [capture(note), capture(another)] });
  expect(f.writes).toEqual(["folder", "note", "rename", "rename", "rename", "trash", "trash"]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("同名、未索引冲突、循环、跨私密边界、父目录含隐藏项均拒绝且不留中断", async () => {
  using f = fixture();
  const a = f.add("a", true), b = f.add("a/b", true), x = f.add("a/b/x.md");
  f.add("X.md");
  const secret = f.add("账号", true);
  const run = async (change: Parameters<typeof changeFiles>[2]) =>
    expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  await run({ kind: "move", sources: [capture(x)], parent: capture(f.root) });
  await run({ kind: "move", sources: [capture(a)], parent: capture(b) });
  await run({ kind: "rename", source: capture(secret), name: "公开" });
  await run({ kind: "note", parent: capture(a), name: "../escape" });
  await run({ kind: "folder", parent: capture(a), name: ".git" });
  f.hidden.add(x.path);
  await run({ kind: "trash", sources: [capture(a)] });
  f.vault.adapter.exists = async () => true;
  await run({ kind: "note", parent: capture(b), name: "未索引" });
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("排队时同名对象被替换，拒绝在新对象上执行，并允许后续操作", async () => {
  using f = fixture();
  const old = f.add("笔记.md");
  const prior = f.ctx.guard.run("git", f.life, async () => { f.remove(old); f.add(old.path); });
  const task = changeFiles(f.ctx, f.life, { kind: "trash", sources: [capture(old)] });
  await prior;
  expect(await task).toHaveProperty("error");
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("校验期间取消或编辑器未保存，不写入且不锁住后续操作", async () => {
  using f = fixture();
  const change = { kind: "note" as const, parent: capture(f.root), name: "取消" };
  f.ctx.editorsClean = async () => false;
  expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  f.ctx.editorsClean = async () => { f.life.active = false; return true; };
  expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("批量操作写到一半关闭，保留中断保护并阻止 Git", async () => {
  using f = fixture();
  const a = f.add("a.md"), b = f.add("b.md");
  const trash = f.vault.trash;
  f.vault.trash = async (item, system) => { await trash(item, system); f.life.active = false; };
  await expect(changeFiles(f.ctx, f.life, { kind: "trash", sources: [capture(a), capture(b)] })).rejects.toThrow();
  expect(f.writes).toEqual(["trash"]);
  expect(f.ctx.guard.state()).toBe("interrupted");
  await expect(f.ctx.guard.run("git", { active: true }, async () => {})).rejects.toThrow("核对");
});

test("目录含宿主未加载的子项或取目录失败，在写入前拒绝", async () => {
  using f = fixture();
  const folder = f.add("附件", true);
  const change = { kind: "trash" as const, sources: [capture(folder)] };
  f.vault.adapter.list = async () => ({ files: ["附件/.hidden"], folders: [] });
  expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  f.vault.adapter.list = async () => { throw Error("unreadable"); };
  expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("两个来源同名或等待后目标目录被替换，整批零写入", async () => {
  using f = fixture();
  const a = f.add("甲", true), b = f.add("乙", true), target = f.add("丙", true);
  const first = f.add("甲/同名.md"), second = f.add("乙/同名.md");
  const change = { kind: "move" as const, sources: [capture(first), capture(second)], parent: capture(target) };
  expect(await changeFiles(f.ctx, f.life, change)).toHaveProperty("error");
  f.ctx.editorsClean = async () => { f.remove(target); f.add("丙", true); return true; };
  expect(await changeFiles(f.ctx, f.life, { ...change, sources: [capture(a), capture(b)] })).toHaveProperty("error");
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("宿主返回成功但目标不在磁盘时标记中断", async () => {
  using f = fixture();
  f.vault.adapter.exists = async () => false;
  const task = changeFiles(f.ctx, f.life, { kind: "folder", parent: capture(f.root), name: "目录" });
  await expect(task).rejects.toThrow();
  expect(f.writes).toEqual(["folder"]);
  expect(f.ctx.guard.state()).toBe("interrupted");
});

test("改名写入异常时释放监听，后续 Git 无法越过保护", async () => {
  using f = fixture();
  const file = f.add("附件.txt");
  f.fileManager.renameFile = async () => { throw Error("模拟写入失败"); };
  await expect(changeFiles(f.ctx, f.life, { kind: "rename", source: capture(file), name: "改名.txt" }))
    .rejects.toThrow("模拟写入失败");
  expect(f.listeners.size).toBe(0);
  expect(f.ctx.guard.state()).toBe("interrupted");
  await expect(f.ctx.guard.run("git", f.life, async () => {})).rejects.toThrow();
});

test("只放过同层 .DS_Store 文件，其他点文件、同名目录和嵌套的意外路径均拒绝", async () => {
  using f = fixture();
  const target = f.add("资料", true);
  const task = () => changeFiles(f.ctx, f.life, { kind: "trash", sources: [capture(target)] });
  for (const path of ["资料/.env", "资料/.DS_Store.bak", "资料/子层/.DS_Store", ".DS_Store"]) {
    f.vault.adapter.list = async () => ({ files: [path], folders: [] });
    expect(await task()).toEqual({ error: expect.stringContaining("未索引") });
  }
  f.vault.adapter.list = async () => ({ files: [], folders: ["资料/.DS_Store"] });
  expect(await task()).toHaveProperty("error");
  expect(f.writes).toEqual([]);
  f.vault.adapter.list = async () => ({ files: ["资料/.DS_Store"], folders: [] });
  expect(await task()).toEqual({ changed: [] });
  expect(f.writes).toEqual(["trash"]);
});

test("改名只等待相关引用落盘，无关笔记持续修改不会制造中断记录", async () => {
  using f = fixture();
  const note = f.add("旧.md"), backlink = f.add("引用.md"), other = f.add("编辑中.md");
  f.ctx.app.metadataCache.resolvedLinks = { "引用.md": { "旧.md": 1 }, "编辑中.md": { "无关.md": 1 } };
  const checks: string[][] = [];
  let dirty = false;
  f.ctx.editorsClean = async (paths?: ReadonlySet<string>) => {
    checks.push([...paths ?? []].sort());
    return !!paths && !paths.has(other.path) && !(dirty && paths.has(backlink.path));
  };
  const edits = setInterval(() => f.listeners.forEach(fn => fn(other)), 60);
  const delay = setTimeout(() => {
    dirty = true;
    f.listeners.forEach(fn => fn(backlink));
  }, 650);
  const flush = setTimeout(() => { dirty = false; }, 1150);
  try {
    const result = await changeFiles(f.ctx, f.life, { kind: "rename", source: capture(note), name: "新" });
    expect(result).toHaveProperty("changed");
    expect(checks.length).toBeGreaterThanOrEqual(2);
    for (const paths of checks) expect(paths).toEqual(["旧.md", "新.md", "引用.md"].sort());
    expect(dirty).toBe(false);
    expect(f.ctx.guard.state()).toBe("idle");
    expect(f.listeners.size).toBe(0);
  } finally { clearInterval(edits); clearTimeout(delay); clearTimeout(flush); }
});

test("目录改名会先检查后代及引用它的外部笔记，未保存时不写入", async () => {
  using f = fixture();
  const dir = f.add("旧", true);
  f.add("旧/子项.md");
  f.ctx.app.metadataCache.resolvedLinks = { "链接.md": { "旧/子项.md": 1 } };
  let checked: string[] = [];
  f.ctx.editorsClean = async (paths?: ReadonlySet<string>) => {
    checked = [...paths ?? []];
    return false;
  };
  expect(await changeFiles(f.ctx, f.life, { kind: "rename", source: capture(dir), name: "新" }))
    .toHaveProperty("error");
  expect(checked.sort()).toEqual(["旧", "新", "旧/子项.md", "新/子项.md", "链接.md"].sort());
  expect(f.writes).toEqual([]);
  expect(f.ctx.guard.state()).toBe("idle");
});

test("库根无贯穿竖线，展开的子树只延续到最后一个同级项，聚焦后从当前目录连起", async () => {
  const { outline, revealPath } = await import("./src/obsidian/navigation/outline");
  using f = fixture();
  const a=f.add("A",true), b=f.add("B",true), child=f.add("A/资料",true);
  const note=f.add("A/资料/笔记.md"), sibling=f.add("A/记录.md"), other=f.add("B/资料",true);
  const touched:string[]=[];
  const children=(p:typeof a)=>{touched.push(p.path);return p.children};
  const open=new Set([a,child,other]);
  const nodes=outline(f.root,open,children);
  expect(nodes.map(n=>[n.item.path,n.depth,n.rails,n.last])).toEqual([
    ["A",0,[],false],["A/资料",1,[],false],["A/资料/笔记.md",2,[1],true],
    ["A/记录.md",1,[],true],["B",0,[],true],
  ]);
  expect(touched).toEqual(["/","A","A/资料"]);
  expect(nodes.every(row => !row.rails.includes(0))).toBeTrue();
  const focused = outline(a,open,children);
  expect(focused.map(row => [row.item.path,row.depth,row.rails])).toEqual([
    ["A/资料",0,[]],["A/资料/笔记.md",1,[0]],["A/记录.md",0,[]],
  ]);
  expect(revealPath(f.root,note)).toEqual([a,child]);
  expect(revealPath(a,note)).toEqual([child]);
  expect(revealPath(a,sibling)).toEqual([]);
  expect(revealPath(b,note)).toBeUndefined();
  open.delete(a);
  expect(outline(f.root,open,children).map(n=>n.item)).toEqual([a,b]);
  open.add(b);expect(outline(f.root,open,children).at(-1)?.empty).toBeTrue();
});

test("展开目录时仍过滤隐藏分支，不将跨级项目放入同级手动顺序",async()=>{
  const {outline}=await import("./src/obsidian/navigation/outline");
  using f=fixture();
  const a=f.add("工作",true),b=f.add("个人空间",true);
  const x=f.add("工作/甲.md"), y=f.add("工作/乙.md"), z=f.add("个人空间/甲.md");
  const hidden=f.add("工作/隐藏",true);f.add("工作/隐藏/手记.md");f.hidden.add(hidden.path);
  const rows=outline(f.root,new Set([a,hidden]),directory(f.ctx).children).map(row=>row.item);
  expect(rows).toContain(a);expect(rows).toContain(b);
  expect(rows).not.toContain(hidden);expect(rows).not.toContain(z);
  const siblings=rows.filter(e=>e.parent===a);
  expect(reorder(siblings,[y],x,false)).toEqual(["乙.md","甲.md"]);
  expect(reorder(siblings,[z],x,false)).toBeUndefined();
});

test("自动展开不暴露私密文件夹、排除目录和只有隐藏项目的空目录", () => {
  using f=fixture();
  const normal=f.add("资料",true);
  f.add("资料/项目",true);f.add("资料/项目/笔记.md");
  f.add("个人空间",true);f.add("个人空间/手记.md");
  f.add("隐藏",true);f.add("隐藏/不显示.md");f.hidden.add("隐藏");
  f.add("空目录",true);
  f.add("其他",true);f.add("其他/隐藏.md");f.hidden.add("其他/隐藏.md");
  expect([...initialBranches(f.ctx)]).toEqual([normal]);
});
