// [INPUT] 真实临时 Git 仓库、可推进的墙钟与本机许可替身。
// [OUTPUT] 自动同步等待、复查、唤醒、停用和避免误写的集成回归。
// [POS] 与 sync.test.ts 共用隔离仓库。
// [PROTOCOL] 不替用户处理未决事项，唯一定时推进来自会话自己的到期时间。
import { expect, test } from "bun:test";
import { existsSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fixture, type Fixture } from "./sync-fixture";
import { SyncEngine } from "./src/obsidian/sync/engine";
import { Session } from "./src/obsidian/sync/session";

async function automatic(f: Fixture, engine = f.engine) {
  const { key } = await engine.inspect();
  expect(key).toBeTruthy();
  let stored: unknown = { key, mode: "auto" }, time = 100;
  const session = new Session(engine, {
    read: () => stored, write: value => { stored = value; },
  }, () => {}, { now: () => time, after: () => () => {} });
  const due = async () => {
    const at = session.next ?? session.reviewAt;
    expect(at).toBeGreaterThan(time);
    time = at!;
    await session.wake();
  };
  return { session, due };
}

test("索引短锁及交接时不碰对方的锁，释放后无需手动同步", () => fixture(async f => {
  const { a, head, git } = f;
  const { session: s, due } = await automatic(f);
  const before = head(), lock = join(a, ".git/index.lock");
  try {
    writeFileSync(join(a, "0.md"), "临时锁");
    writeFileSync(lock, "其他 Git 的锁");
    await s.run(true);
    expect(s.report?.state).toBe("locked");
    expect(s.suspended).toBeFalse();
    await due();
    expect(readFileSync(lock, "utf8")).toBe("其他 Git 的锁");
    expect(head(a)).toBe(before);
    rmSync(lock);
    await due();
    expect(s.report?.state).toBe("synced");
    expect(head()).toBe(head(a));
    expect(git(a, "rev-list", "--count", before + "..HEAD")).toBe("1");
  } finally { s.close(); }
}), 30000);

test("重载排在旧执行者之前，只在旧实例释放后自动接续", () => fixture(async f => {
  const { key } = await f.engine.inspect();
  const { session: s, due } = await automatic(f, new SyncEngine(f.opts));
  try {
    expect((await f.engine.run(key)).state).toBe("synced");
    const before = f.head();
    writeFileSync(join(f.a, "0.md"), "交接");
    await s.run(true);
    expect(s.report?.state).toBe("other");
    expect(s.reviewAt).toBeDefined();
    await due();
    expect(f.head(f.a)).toBe(before);
    expect(s.report?.state).toBe("other");
    f.engine.close();
    await due();
    expect(s.trigger).toBe("edit");
    await due();
    expect(s.report?.state).toBe("synced");
    expect(f.head()).not.toBe(before);
    expect(f.head(f.a)).toBe(f.head());
  } finally { s.close(); }
}), 30000);

test("另一工具暂存后只读复查，提交完成后自动推送，不产生额外提交", () => fixture(async f => {
  const { a, git, head } = f;
  const { session: s, due } = await automatic(f);
  const before = head();
  try {
    writeFileSync(join(a, "0.md"), "手工提交");
    git(a, "add", "0.md");
    const index = readFileSync(join(a, ".git/index"));
    await s.run(true);
    expect(s.report?.state).toBe("staged");
    expect(s.reviewAt).toBeDefined();
    await due();
    expect(readFileSync(join(a, ".git/index"))).toEqual(index);
    expect(head()).toBe(before);
    expect(s.activity.recent).toHaveLength(1);
    git(a, "commit", "-m", "其他工具的提交");
    const external = head(a);
    await due();
    expect(s.report?.state).toBe("synced");
    expect(head()).toBe(external);
    expect(head(a)).toBe(external);
  } finally { s.close(); }
}), 30000);

test("原库暂时离线，重新出现后仍按原许可核验，换库不接管", () => fixture(async f => {
  const { session: s, due } = await automatic(f);
  const missing = f.a + ".old";
  try {
    renameSync(f.a, missing);
    await s.run(true);
    expect(s.reviewAt).toBeDefined();
    renameSync(missing, f.a);
    await due();
    expect(s.report?.state).toBe("synced");
    renameSync(f.a, missing);
    await s.run(true);
    renameSync(f.b, f.a);
    writeFileSync(join(f.a, "1.md"), "不同仓库");
    await due();
    expect(s.report?.state).toBe("approval");
    expect(s.next).toBeUndefined();
    expect(f.head(f.a)).toBe(f.head());
  } finally { s.close(); }
}), 30000);

test("中断标记不自动清理，核对并解除保护后可以自行恢复", () => fixture(async f => {
  const { session: s, due } = await automatic(f);
  try {
    await expect(f.guard.run("images", f.opts.scope, async () => {
      writeFileSync(join(f.a, "1.md"), "保留现场");
      throw Error("中断");
    })).rejects.toThrow("中断");
    await s.run(true);
    expect(s.report?.state).toBe("interrupted");
    expect(s.reviewAt).toBeDefined();
    await due();
    expect(f.guard.state()).toBe("interrupted");
    expect(f.head(f.a)).toBe(f.head());
    f.guard.acknowledge();
    await due();
    expect(s.trigger).toBe("edit");
    await due();
    expect(s.report?.state).toBe("synced");
    expect(f.git(f.origin, "show", "main:1.md")).toBe("保留现场");
  } finally { s.close(); }
}), 30000);

test("冲突复查不处理文件，外部工具完成合并后才续传", () => fixture(async f => {
  const { a, b, save, head, git } = f;
  const { session: s, due } = await automatic(f);
  try {
    writeFileSync(join(a, "0.md"), "本地");
    writeFileSync(join(b, "0.md"), "远端");
    save(b);
    const before = head();
    await s.run(true);
    expect(s.report?.state).toBe("conflict");
    expect(s.reviewAt).toBeDefined();
    const conflict = readFileSync(join(a, "0.md"));
    await due();
    expect(readFileSync(join(a, "0.md"))).toEqual(conflict);
    expect(existsSync(join(a, ".git/MERGE_HEAD"))).toBeTrue();
    expect(head()).toBe(before);
    writeFileSync(join(a, "0.md"), "人工解决");
    git(a, "add", "0.md");
    await due();
    expect(head()).toBe(before);
    git(a, "commit", "-m", "已人工处理");
    const merged = head(a);
    await due();
    expect(s.report?.state).toBe("synced");
    expect(head()).toBe(merged);
  } finally { s.close(); }
}), 30000);

test("取消暂存但仍在编辑时不会被重新提交，外部提交后再同步", () => fixture(async f => {
  const { a, head, git } = f, { session: s, due } = await automatic(f);
  const before = head();
  try {
    writeFileSync(join(a, "0.md"), "待核对");
    git(a, "add", "0.md");
    await s.run(true);
    git(a, "restore", "--staged", "--", "0.md");
    await due();
    expect(s.needsClean).toBeTrue();
    expect(s.next).toBeUndefined();
    expect(git(a, "diff", "--cached", "--name-only")).toBe("");
    expect(head(a)).toBe(before);
    expect(head()).toBe(before);
    git(a, "commit", "-am", "已核对");
    await due();
    expect(s.report?.state).toBe("synced");
    expect(head()).toBe(head(a));
  } finally { s.close(); }
}), 30000);

test("旧插件仍启用或分支未切回时不写入，恢复原目标后自动接续", () => fixture(async f => {
  const { a, git, head, opts } = f, { session: s, due } = await automatic(f);
  const before = head();
  try {
    opts.legacyEnabled = () => true;
    await s.run(true);
    expect(s.report?.state).toBe("legacy");
    const other = "codex/local";
    git(a, "switch", "-qc", other);
    opts.legacyEnabled = () => false;
    writeFileSync(join(a, "1.md"), "另一分支");
    await due();
    expect(s.report?.state).toBe("repository");
    expect(git(a, "branch", "--show-current")).toBe(other);
    expect(head()).toBe(before);
    expect(head(a)).toBe(before);
    git(a, "commit", "-am", "另一分支专用");
    git(a, "switch", "-q", "main");
    await due();
    expect(s.report?.state).toBe("synced");
    expect(head()).toBe(before);
  } finally { s.close(); }
}), 30000);

test("提交途中被替换的索引锁不会被删除或冒用", () => fixture(async f => {
  const { engine, a, git, head, opts } = f;
  const { key } = await engine.inspect(), before = head(), lock = join(a, ".git/index.lock");
  writeFileSync(join(a, "1.md"), "待同步");
  let replaced = false;
  opts.editorsClean = async () => {
    if (existsSync(lock) && !replaced) {
      rmSync(lock);
      writeFileSync(lock, "新持有者", { flag: "wx" });
      replaced = true;
    }
    return true;
  };
  expect((await engine.run(key)).state).toBe("abnormal");
  expect(replaced).toBeTrue();
  expect(readFileSync(lock, "utf8")).toBe("新持有者");
  expect(head(a)).toBe(before);
  expect(head()).toBe(before);
  expect(git(a, "diff", "--cached", "--name-only")).toBe("");
}), 30000);

test("启动时路径暂不可用也能建立会话，首次挂载时校验既有许可", () => fixture(async f => {
  const { key } = await f.engine.inspect();
  const missing = f.a + ".awaiting";
  renameSync(f.a, missing);
  const engine = new SyncEngine(f.opts);
  try {
    expect((await engine.run(key)).state).toBe("repository");
    renameSync(missing, f.a);
    expect((await engine.run(key)).state).toBe("synced");
  } finally { engine.close(); }
}), 30000);

test("首次读取进程启动时间失败不抢占、不写入，进程身份可核验后自动恢复", () => fixture(async f => {
  const { key } = await f.engine.inspect(), before = f.head();
  writeFileSync(join(f.a, "0.md"), "进程核实后提交");
  // 单独进程隔离启动时间缓存和系统调用替身。只让第一次 ps 失败。
  const program = `
    import { mock } from "bun:test";
    const cp = await import("node:child_process"), original = cp.spawnSync;
    let calls = 0, now = 0;
    mock.module("node:child_process", () => ({ ...cp, spawnSync: (...args) =>
      args[0] === "/bin/ps" && calls++ === 0 ? { status: 1 } : original(...args) }));
    const { VaultGuard } = await import("./src/obsidian/vault-guard");
    const { SyncEngine } = await import("./src/obsidian/sync/engine");
    const { Session } = await import("./src/obsidian/sync/session");
    const root = ${JSON.stringify(f.a)}, store = ${JSON.stringify(f.opts.store)};
    const guard = new VaultGuard(() => root, ${JSON.stringify(join(f.dir, "guards"))});
    const engine = new SyncEngine({root, store, guard, scope:{active:true}, legacyEnabled:()=>false, editorsClean:async()=>true});
    const local = { read: () => ({ key: ${JSON.stringify(key)}, mode:"auto" }), write: () => {} };
    const s = new Session(engine, local, () => {}, {now:()=>now, after:()=>()=>{}});
    try {
      await s.run(true);
      const first = { state:s.report?.state, next:s.next, guard:guard.state(),
        head:cp.execFileSync("/usr/bin/git",["rev-parse","HEAD"],{cwd:root,encoding:"utf8"}).trim() };
      if (s.next) { now = s.next; await s.wake(); }
      console.log(JSON.stringify({ first, calls, state:s.report?.state }));
    } finally { s.close(); }
  `;
  const child = Bun.spawn([process.execPath, "-e", program], { cwd: import.meta.dir, stdout: "pipe", stderr: "pipe" });
  const received = await new Response(child.stdout).text();
  expect(await child.exited).toBe(0);
  expect(JSON.parse(received)).toEqual({ first: { state: "busy", next: 10000, guard: "idle", head: before },
    calls: 2, state: "synced" });
  expect(f.head(f.a)).toBe(f.head());
  expect(f.head()).not.toBe(before);
}), 30000);
