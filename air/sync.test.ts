// [INPUT] 隔离临时目录、裸远端和两个真实克隆。
// [OUTPUT] 同步、拒绝写入、并发和恢复回归。
// [POS] 不依赖 Obsidian 或真实账号。
// [PROTOCOL] Git 只接触测试创建的仓库，测试完成后清除临时数据。
import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ownerRecord, VaultGuard } from "./src/obsidian/vault-guard";
import { SyncEngine } from "./src/obsidian/sync/engine";
import { targetKeys } from "./src/obsidian/sync/repository";
import { Session } from "./src/obsidian/sync/session";
import { renderConflict, type ConflictChoice } from "./src/obsidian/sync/conflicts";

async function fixture(work: (fixture: ReturnType<typeof setup>) => Promise<void>) {
  const dir = mkdtempSync(join(tmpdir(), "air-sync-"));
  const home = process.env.HOME;
  try {
    process.env.HOME = dir;
    const f = setup(dir);
    try { await work(f); }
    finally { f.engine.close(); }
  } finally {
    process.env.HOME = home;
    rmSync(dir, { recursive: true, force: true });
  }
}

function setup(dir: string) {
  const a = join(dir, "本地 库"), b = join(dir, "另一个库"), origin = join(dir, "origin.git");
  function git(cwd: string, ...args: string[]) {
    const env = { ...process.env };
    for (const key of Object.keys(env)) if (key.startsWith("GIT_")) delete env[key];
    return execFileSync("/usr/bin/git", args, { cwd, env, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();
  }
  git(dir, "init", "--bare", "-b", "main", origin);
  git(dir, "clone", origin, a);
  function identity(root: string) {
    git(root, "config", "user.name", "Air Test");
    git(root, "config", "user.email", "air@example.invalid");
  }
  function save(root: string, name = "保存") {
    git(root, "add", "-A");
    git(root, "commit", "-m", name);
    git(root, "push", "origin", "main");
  }
  identity(a);
  for (let i = 0; i < 10; i++) writeFileSync(join(a, i + ".md"), String(i));
  save(a, "初始");
  git(dir, "clone", origin, b);
  identity(b);
  const guard = new VaultGuard(() => a, join(dir, "guards"));
  const opts = { root: a, guard, store: join(dir, "owners"), scope: { active: true },
    legacyEnabled: () => false, editorsClean: async () => true };
  const engine = new SyncEngine(opts);
  const head = (root = origin) => git(root, "rev-parse", "HEAD");
  const hook = (root: string, name: string, script: string) => {
    const path = join(root, "hooks", name);
    writeFileSync(path, "#!/bin/sh\n" + script + "\n", { mode: 0o700 });
    return path;
  };
  return { a, b, dir, origin, git, save, head, guard, opts, engine, hook };
}

test("同一卷重挂后设备号变化不影响新许可，换卷、换目录、换目标仍隔离", () => {
  const dir = { dev: 16777241n, ino: 123n, birthtimeNs: 456n };
  const keys = (stats = dir, volume = "volume-a", root = "/vault", branch = "refs/heads/main\n", remote = "/origin") =>
    targetKeys(root, stats, branch, remote, volume);
  const original = keys();
  const remounted = keys({ ...dir, dev: 16777240n });
  expect(remounted.legacyKey).not.toBe(original.legacyKey);
  expect(remounted.key).toBe(original.key);
  expect(original.key).not.toBe(original.legacyKey);
  for (const changed of [keys(dir, "volume-b"), keys({ ...dir, ino: 124n }), keys({ ...dir, birthtimeNs: 457n }),
    keys(dir, "volume-a", "/other"), keys(dir, "volume-a", "/vault", "other"),
    keys(dir, "volume-a", "/vault", undefined, "/other")]) {
    expect(changed.key).not.toBe(original.key);
  }
});

test("只升级精确匹配并已回读远端的旧许可，暂停模式不变，替换同路径仓库后拒绝", () => fixture(async f => {
  const { engine, a, b, origin, git, head } = f;
  const { key, legacyKey } = await engine.inspect();
  expect(legacyKey).toBeTruthy();
  if (process.platform === "darwin") expect(key).not.toBe(legacyKey);
  let stored: unknown = { key: legacyKey, mode: "paused" };
  const session = new Session(engine, { read: () => stored, write: v => { stored = v; } }, () => {});
  try {
    await session.inspect();
    expect(session.report?.state).toBe("ready");
    renameSync(origin, origin + ".offline");
    await session.run();
    expect(session.report?.state).toBe("offline");
    expect(stored).toEqual({ key: legacyKey, mode: "paused" });
    renameSync(origin + ".offline", origin);
    await session.run();
    expect(session.report?.state).toBe("synced");
    expect(stored).toEqual({ key, mode: "paused" });
    const before = head();
    renameSync(join(a, ".git"), join(f.dir, "old.git"));
    renameSync(join(b, ".git"), join(a, ".git"));
    writeFileSync(join(a, "0.md"), "待核对");
    await session.run();
    expect(session.report?.state).toBe("approval");
    expect(git(a, "rev-parse", "HEAD")).toBe(before);
    expect(head()).toBe(before);
  } finally { session.close(); }
}), 30000);

test("断网仍先提交，重连遇到拒推，重试不重复提交并回查远端", () => fixture(async f => {
  const { engine, a, origin, git, head } = f;
  const { key } = await engine.inspect();
  expect(key).toBeTruthy();
  const before = head();
  renameSync(origin, origin + ".offline");
  writeFileSync(join(a, "新 笔记.md"), "离线编辑");
  expect(await engine.run(key)).toMatchObject({state:"offline",pending:true});
  expect(head(a)).not.toBe(before);
  renameSync(origin + ".offline", origin);
  const reject = f.hook(origin, "pre-receive", "exit 1");
  expect((await engine.run(key)).state).toBe("push");
  expect(head()).toBe(before);
  rmSync(reject);
  expect((await engine.run(key)).state).toBe("synced");
  expect(head()).toBe(head(a));
  expect(git(origin, "rev-list", "--count", "HEAD")).toBe("2");
  expect(git(origin, "show", "HEAD:新 笔记.md")).toBe("离线编辑");
}), 30000);

test("双端独立编辑先提交再合并；同文件冲突保留双方并停止", () => fixture(async f => {
  const { engine, a, b, save, head, git } = f;
  const { key } = await engine.inspect();
  writeFileSync(join(a, "0.md"), "本地");
  writeFileSync(join(b, "1.md"), "远端");
  save(b);
  expect((await engine.run(key)).state).toBe("synced");
  expect(git(a, "log", "-1", "--format=%s")).toBe("合并远端更新");
  expect(git(a, "show", "HEAD^1:0.md")).toBe("本地");
  expect(git(a, "show", "HEAD^2:1.md")).toBe("远端");
  expect(head()).toBe(head(a));
  git(b, "pull", "--ff-only");
  writeFileSync(join(a, "2.md"), "本地冲突");
  writeFileSync(join(b, "2.md"), "远端冲突");
  save(b);
  expect(await engine.run(key)).toMatchObject({state:"conflict",conflictNotes:1});
  expect((await engine.run(key)).state).toBe("conflict");
  expect(git(a, "show", ":2:2.md")).toBe("本地冲突");
  expect(git(a, "show", ":3:2.md")).toBe("远端冲突");
  expect(head()).toBe(head(b));
}), 30000);

test("停用、旧插件、未授权、目标变化、仓库锁、未保存、原暂存全部拒绝", () => fixture(async f => {
  const { engine, opts, a, b, git, head } = f;
  const { key } = await engine.inspect();
  const before = head();
  writeFileSync(join(a, "0.md"), "待提交");
  opts.legacyEnabled = () => true;
  expect((await engine.run(key)).state).toBe("legacy");
  opts.legacyEnabled = () => false;
  expect((await engine.run(undefined)).state).toBe("approval");
  git(a, "remote", "set-url", "origin", b);
  expect((await engine.run(key)).state).toBe("approval");
  git(a, "remote", "set-url", "origin", f.origin);
  const lock = join(a, ".git/index.lock");
  writeFileSync(lock, "其他进程");
  expect((await engine.run(key)).state).toBe("abnormal");
  expect(readFileSync(lock, "utf8")).toBe("其他进程");
  rmSync(lock);
  opts.editorsClean = async () => false;
  expect((await engine.run(key)).state).toBe("editing");
  opts.editorsClean = async () => true;
  git(a, "add", "0.md");
  writeFileSync(join(a, "0.md"), "下一版");
  const previous = readFileSync(join(a, ".git/index"));
  expect((await engine.run(key)).state).toBe("staged");
  expect(readFileSync(join(a, ".git/index"))).toEqual(previous);
  expect(git(a, "show", ":0.md")).toBe("待提交");
  opts.scope.active = false;
  expect((await engine.run(key)).state).toBe("stopped");
  expect(head(a)).toBe(before);
  expect(head()).toBe(before);
}), 30000);

test("小库批量删除双向同步，批量纯改名仍单独统计", () => fixture(async f => {
  const { a, b, git, save, engine, head, origin } = f;
  const { key } = await engine.inspect();
  const before = head();
  for (let i = 0; i < 2; i++) rmSync(join(a, i + ".md"));
  expect((await engine.run(key)).state).toBe("synced");
  expect(head()).toBe(head(a));
  expect(git(origin, "log", "-1", "--format=%s")).toBe("删除 2 篇笔记");
  expect(git(origin, "show", before + ":0.md")).toBe("0");
  expect(git(a, "diff", "--cached", "--name-only")).toBe("");
  for (let i = 4; i < 6; i++) renameSync(join(a, i + ".md"), join(a, "移动 " + i + ".md"));
  expect((await engine.run(key)).state).toBe("synced");
  expect(git(origin, "log", "-1", "--format=%s")).toBe("移动 2 篇笔记");
  git(b, "pull", "--ff-only");
  for (let i = 2; i < 4; i++) rmSync(join(b, i + ".md"));
  save(b);
  expect((await engine.run(key)).state).toBe("synced");
  expect(head(a)).toBe(head(b));
  expect(readdirSync(a)).not.toContain("2.md");
  expect(readdirSync(a)).not.toContain("3.md");
  expect(git(a, "status", "--porcelain")).toBe("");
}), 30000);

for (const at of [1, 2]) test("外部 Git 在第 " + at + " 次存盘检查时暂存，不能提交或覆盖", () => fixture(async f => {
  const { a, git, engine, opts, head } = f;
  const { key } = await engine.inspect();
  writeFileSync(join(a, "3.md"), "Air 改动");
  let checks = 0;
  opts.editorsClean = async () => {
    if (++checks === at) {
      writeFileSync(join(a, "1.md"), "外部暂存");
      git(a, "add", "1.md");
    }
    return true;
  };
  expect((await engine.run(key)).state).toBe("changed");
  expect(git(a, "show", ":1.md")).toBe("外部暂存");
  expect(git(a, "show", ":3.md")).toBe("3");
  expect(head()).toBe(head(a));
}), 30000);

test("相同进程两实例轮流接管；等待期间停用或旧插件启动均不写入", () => fixture(async f => {
  const { a, guard, engine, opts, head } = f;
  const { key } = await engine.inspect();
  const other = new SyncEngine({ ...opts, guard: new VaultGuard(() => a, join(f.dir, "guards")) });
  try {
    expect((await engine.run(key)).state).toBe("synced");
    expect((await other.run(key)).state).toBe("other");
    engine.close();
    expect((await other.run(key)).state).toBe("synced");
    other.close();
    writeFileSync(join(a, "0.md"), "停止");
    const pending = new SyncEngine(opts);
    let run!: Promise<{state: string}>;
    await guard.run("images", opts.scope, async () => {
      run = pending.run(key);
      opts.legacyEnabled = () => true;
    });
    expect((await run).state).toBe("legacy");
    opts.legacyEnabled = () => false;
    await guard.run("navigation", opts.scope, async () => {
      run = pending.run(key);
      pending.close();
    });
    expect((await run).state).toBe("stopped");
    expect(head(a)).toBe(head());
  } finally { other.close(); }
}), 30000);

test("独立进程持有执行权，中途退出后须人工核对才能恢复", () => fixture(async f => {
  const { a, engine, guard, head, opts } = f;
  const { key } = await engine.inspect();
  const input = JSON.stringify({ root: a, store: opts.store, scope: opts.scope });
  const program = `
    import { SyncEngine } from "${import.meta.dir}/src/obsidian/sync/engine.ts";
    import { VaultGuard } from "${import.meta.dir}/src/obsidian/vault-guard.ts";
    const options = ${input};
    const guard = new VaultGuard(() => options.root, ${JSON.stringify(join(f.dir, "guards"))});
    let checks = 0;
    const engine = new SyncEngine({ ...options, guard, legacyEnabled: () => false,
      editorsClean: async () => { if (++checks === 4) process.exit(43); return checks > 1; } });
    const ready = await engine.run(${JSON.stringify(key)});
    console.log(ready.state);
    await Bun.stdin.text();
    await engine.run(${JSON.stringify(key)});
  `;
  writeFileSync(join(a, "0.md"), "待恢复");
  const child = Bun.spawn([process.execPath, "-e", program], { cwd: import.meta.dir, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  try {
    const line = await child.stdout.getReader().read();
    expect(new TextDecoder().decode(line.value).trim()).toBe("editing");
    expect((await engine.run(key)).state).toBe("other");
  } finally { child.stdin.end(); }
  expect(await child.exited).toBe(43);
  expect(guard.state()).toBe("interrupted");
  expect((await engine.run(key)).state).toBe("interrupted");
  expect(head()).toBe(head(a));
  guard.acknowledge();
  expect((await engine.run(key)).state).toBe("synced");
  expect(head()).toBe(head(a));
}), 30000);

test("推送返回成功但远端被另一提交推进，不能误报已同步", () => fixture(async f => {
  const { a, origin, engine, git, head } = f;
  const { key } = await engine.inspect();
  f.hook(origin, "post-receive", [
    "export GIT_AUTHOR_NAME=Test GIT_COMMITTER_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_EMAIL=test@example.invalid",
    "next=$(git commit-tree HEAD^{tree} -p HEAD -m concurrent)",
    "git update-ref refs/heads/main \"$next\"",
  ].join("\n"));
  writeFileSync(join(a, "0.md"), "并发推送");
  expect((await engine.run(key)).state).toBe("unverified");
  expect(head(a)).not.toBe(head());
  expect(git(origin, "rev-parse", "HEAD^")).toBe(head(a));
}), 30000);

test("合并前出现并发编辑，保留新内容并停止，撤销本机授权不再执行", () => fixture(async f => {
  const { engine, a, b, opts, head, save, git } = f;
  const { key } = await engine.inspect();
  const local = head(a);
  writeFileSync(join(b, "1.md"), "其他机器");
  save(b);
  let checks = 0;
  opts.editorsClean = async () => {
    if (++checks === 2) writeFileSync(join(a, "1.md"), "刚刚保存");
    return true;
  };
  expect((await engine.run(key)).state).toBe("changed");
  expect(head(a)).toBe(local);
  expect(readFileSync(join(a, "1.md"), "utf8")).toBe("刚刚保存");
  let permitted = true;
  opts.editorsClean = async () => { permitted = false; return true; };
  expect((await engine.run(key, () => permitted)).state).toBe("approval");
  expect(git(a, "show", ":1.md")).toBe("1");
  expect(head(a)).toBe(local);
  expect(head()).toBe(head(b));
}), 30000);

test("自动同步一次删除 342 项后继续调度，历史可读且忽略项不上传", () => fixture(async f => {
  const { engine, a, git, head, save, origin } = f;
  const { key } = await engine.inspect();
  for (let i = 10; i < 350; i++) writeFileSync(join(a, i + ".md"), String(i));
  save(a);
  const before = head();
  for (let i = 0; i < 342; i++) rmSync(join(a, i + ".md"));
  writeFileSync(join(a, ".gitignore"), "private\n");
  writeFileSync(join(a, "private"), "不上行");
  const session = new Session(engine, { read: () => ({ key, mode:"auto" }), write: () => {} }, () => {});
  try {
    await session.run(true);
    expect(session.report?.state).toBe("synced");
    expect(session.suspended).toBeFalse();
    expect(session.trigger).toBe("idle");
  } finally { session.close(); }
  expect(head(a)).toBe(head());
  expect(git(origin, "diff", "--diff-filter=D", "--name-only", before, "HEAD").split("\n")).toHaveLength(342);
  expect(git(origin, "show", "HEAD^:341.md")).toBe("341");
  expect(git(origin, "ls-tree", "--name-only", "HEAD", "private")).toBe("");
  expect(git(a, "diff", "--cached", "--name-only")).toBe("");
}), 30000);

test("Git 非交互环境与原有提交检查生效，拒绝提交后不污染暂存区", () => fixture(async f => {
  const { engine, a, git, head, hook } = f;
  const { key } = await engine.inspect();
  const check = hook(join(a, ".git"), "pre-commit", [
    'test "$GIT_TERMINAL_PROMPT" = 0 || exit 0',
    'test "$GIT_ASKPASS" = /usr/bin/false || exit 0',
    'test "$SSH_ASKPASS_REQUIRE" = never || exit 0',
    'test "$GCM_INTERACTIVE" = never || exit 0',
    'case "$GIT_SSH_COMMAND" in *BatchMode=yes*) exit 1 ;; esac',
  ].join("\n"));
  writeFileSync(join(a, "1.md"), "待检查");
  expect((await engine.run(key)).state).toBe("failed");
  expect(head(a)).toBe(head());
  expect(git(a, "diff", "--cached", "--name-only")).toBe("");
  expect(readFileSync(join(a, "1.md"), "utf8")).toBe("待检查");
  rmSync(check);
  expect((await engine.run(key)).state).toBe("synced");
}), 30000);

for (const scenario of ["延迟刷新", "仍有编辑", "撤销授权", "停用", "切换目标"] as const) {
  test("远端合并后编辑器" + scenario, () => fixture(async f => {
    const { a, b, opts, engine, save, head, git } = f;
    const { key } = await engine.inspect();
    writeFileSync(join(a, "1.md"), "等待推送");
    writeFileSync(join(b, "0.md"), "远端更新");
    save(b);
    const remote = head();
    let polls = 0, since = 0, approved = true;
    opts.editorsClean = async () => {
      if (readFileSync(join(a, "0.md"), "utf8") !== "远端更新") return true;
      if (++polls === 1) {
        since = performance.now();
        if (scenario === "撤销授权") approved = false;
        if (scenario === "停用") opts.scope.active = false;
        if (scenario === "切换目标") git(a, "remote", "set-url", "origin", b);
      }
      return scenario === "延迟刷新" && polls >= 3;
    };
    const result = await engine.run(key, () => approved);
    const elapsed = performance.now() - since;
    expect(polls).toBeGreaterThan(0);
    expect(readFileSync(join(a, "0.md"), "utf8")).toBe("远端更新");
    expect(readFileSync(join(a, "1.md"), "utf8")).toBe("等待推送");
    if (scenario === "延迟刷新") {
      expect(result.state).toBe("synced");
      expect(head()).toBe(head(a));
      expect(head()).not.toBe(remote);
      return;
    }
    expect(head()).toBe(remote);
    if (scenario === "仍有编辑") {
      expect(result.state).toBe("editing");
      expect(polls).toBeGreaterThan(1);
      expect(elapsed).toBeWithin(1400, 3000);
    } else {
      expect(result.state).toBe(scenario === "停用" ? "stopped" : "approval");
      expect(polls).toBe(1);
    }
  }), 30000);
}

test("同一进程重载笔记库时旧会话取消计时，新会话只在交接后同步", () => fixture(async f => {
  const { key } = await f.engine.inspect();
  const local = { read: () => ({key, mode:"auto"}), write: () => { throw Error("不应改动本机许可"); } };
  const first = new Session(f.engine, local, () => {});
  const next = new Session(new SyncEngine(f.opts), local, () => {});
  try {
    await first.run(true);
    expect(first.report?.state).toBe("synced");
    first.edited();
    expect(first.next).toBeDefined();
    await next.run(true);
    expect(next.report?.state).toBe("other");
    first.close();
    expect(first.next).toBeUndefined();
    await next.run();
    expect(next.report?.state).toBe("synced");
    first.close();
    expect(readdirSync(f.opts.store)).toHaveLength(1);
  } finally { first.close(); next.close(); }
}), 30000);

test("进程号复用和损坏标记只能在互斥内回收，正常活体保留，损坏不影响卸载", () => fixture(async f => {
  const { engine, opts, guard } = f;
  const { key } = await engine.inspect();
  opts.editorsClean = async () => false;
  expect((await engine.run(key)).state).toBe("editing");
  const files = readdirSync(opts.store);
  expect(files.length).toBe(1);
  const file = join(opts.store, files[0]);
  const raw = readFileSync(file, "utf8");
  const owner = JSON.parse(raw);
  expect(owner.pid).toBe(process.pid);
  expect(owner.started).toBe(ownerRecord().started);
  expect(owner.token).toBeTruthy();
  const second = new SyncEngine(opts);
  try {
    expect((await second.run(key)).state).toBe("other");
    expect(readFileSync(file, "utf8")).toBe(raw);
    // 模拟重启后原 PID 由新进程占用。旧实例的卸载不能误删后来者的标记。
    const old = JSON.stringify({ ...owner, started: "Mon Jan  1 00:00:00 2001" });
    writeFileSync(file, old);
    let pending!: ReturnType<SyncEngine["run"]>;
    await guard.run("images", opts.scope, async () => {
      pending = second.run(key);
      await Bun.sleep(30);
      expect(readFileSync(file, "utf8")).toBe(old);
    });
    expect((await pending).state).toBe("editing");
    engine.close();
    expect(JSON.parse(readFileSync(file, "utf8")).token).not.toBe(owner.token);
    writeFileSync(file, "{");
    expect(() => second.close()).not.toThrow();
    expect(readFileSync(file, "utf8")).toBe("{");
    const third = new SyncEngine(opts);
    try {
      expect((await third.run(key)).state).toBe("editing");
      expect(readdirSync(opts.store)).toEqual(files);
    } finally { third.close(); }
    expect(readdirSync(opts.store)).toEqual([]);
  } finally { second.close(); }
}), 30000);

for (const custom of [false, true]) {
  test("纯拉取后 origin/main 与远端一致" + (custom ? "（自定义抓取映射）" : "（默认跟踪）"), () => fixture(async f => {
    const { a, b, git, engine, save, head } = f;
    const { key } = await engine.inspect();
    if (custom) git(a, "config", "--replace-all", "remote.origin.fetch", "refs/heads/main:refs/remotes/origin/custom");
    writeFileSync(join(b, "0.md"), "只在另一台机器上修改");
    save(b);
    expect(git(a, "rev-parse", "refs/remotes/origin/main")).not.toBe(head());
    expect((await engine.run(key)).state).toBe("synced");
    expect(head(a)).toBe(head());
    expect(git(a, "rev-parse", "refs/remotes/origin/main")).toBe(head());
    if (!custom) {
      expect(git(a, "status", "--porcelain=v2", "--branch")).toContain("# branch.ab +0 -0");
    } else {
      expect(git(a, "for-each-ref", "refs/remotes/origin/custom")).toBe("");
      expect(git(a, "config", "remote.origin.fetch")).toBe("refs/heads/main:refs/remotes/origin/custom");
      writeFileSync(join(a, "1.md"), "接着本地推送");
      expect((await engine.run(key)).state).toBe("synced");
      expect(git(a, "rev-parse", "refs/remotes/origin/main")).toBe(head());
    }
  }), 30000);
}


async function conflict(f: ReturnType<typeof setup>) {
  const { a, b, engine, save } = f;
  const { key } = await engine.inspect();
  writeFileSync(join(a, "0.md"), "本机\n");
  writeFileSync(join(b, "0.md"), "远端\n");
  writeFileSync(join(b, "1.md"), "自动合并\n");
  save(b);
  expect((await engine.run(key)).state).toBe("conflict");
  const preview = await engine.inspectConflicts(key);
  expect(preview.state).toBe("conflict");
  expect(preview.issue).toBeUndefined();
  expect(preview.snapshot).toBeDefined();
  const snapshot = preview.snapshot!;
  const choices: ConflictChoice[] = [{ id: snapshot.files[0].blocks[0].id, kind: "manual", text: "手动合并\n" }];
  return { key, snapshot, choices };
}

test("Air 冲突预览、取消和一次手写合并，保留 Git 自动合并项", () => fixture(async f => {
  const { engine, a, origin, head, git } = f;
  const { key, snapshot, choices } = await conflict(f);
  const file = snapshot.files[0];
  expect(file.path).toBe("0.md");
  expect(renderConflict(file, [])).toBe(readFileSync(join(a, "0.md"), "utf8"));
  expect(file.blocks[0].base?.trim()).toBe("0");
  expect(file.blocks[0].local).toBe("本机\n");
  expect(file.blocks[0].remote).toBe("远端\n");
  const parents = [head(a), head()];
  expect((await engine.inspectConflicts(key)).snapshot).toEqual(snapshot);
  expect([head(a), head()]).toEqual(parents);
  const result = await engine.resolveConflicts(key, snapshot, choices);
  expect(result).toMatchObject({state:"synced", committed:true});
  expect(git(origin, "log", "-1", "--format=%s")).toBe("解决 1 篇笔记的合并冲突");
  expect(git(origin, "show", "HEAD:0.md")).toBe("手动合并");
  expect(git(origin, "show", "HEAD:1.md")).toBe("自动合并");
  expect(git(a, "log", "-1", "--format=%P")).toBe(parents.join(" "));
  expect(git(a, "status", "--porcelain")).toBe("");
}), 30000);

test("多篇多段手动选择、双边新增无共同版本，完整保留上下文", () => fixture(async f => {
  const { engine, a, b, git, save, origin } = f;
  const { key } = await engine.inspect();
  const lines = Array.from({ length: 12 }, (_, i) => "中间第 " + i + " 行\n").join("");
  const article = (side: string) => "题头\n" + side + "甲\n" + lines + side + "乙\n尾注\n";
  writeFileSync(join(b, "0.md"), article("基线"));
  save(b);
  git(a, "pull", "--ff-only");
  for (const [root, side] of [[a, "本机"], [b, "远端"]]) {
    writeFileSync(join(root, "0.md"), article(side));
    writeFileSync(join(root, "1.md"), side + "丙\n");
    writeFileSync(join(root, "2.md"), side + "丁\n");
    writeFileSync(join(root, "两个 [新增].md"), side + "戊\n");
  }
  save(b);
  expect((await engine.run(key)).state).toBe("conflict");
  const result = await engine.inspectConflicts(key);
  expect(result.issue).toBeUndefined();
  const snapshot = result.snapshot!;
  expect(git(a, "show", "HEAD:0.md")).toBe(article("本机").trimEnd());
  expect(git(a, "show", "MERGE_HEAD:0.md")).toBe(article("远端").trimEnd());
  expect(snapshot.files).toHaveLength(4);
  const [first, second, third, added] = snapshot.files;
  expect(first.blocks).toHaveLength(2);
  expect(first.blocks[1].before).toBe(lines);
  expect(first.tail).toBe("尾注\n");
  expect(added.blocks[0].base).toBeUndefined();
  const choices: ConflictChoice[] = [
    { id: first.blocks[0].id, kind: "local" }, { id: first.blocks[1].id, kind: "base" },
    { id: second.blocks[0].id, kind: "remote" }, { id: third.blocks[0].id, kind: "both" },
    { id: added.blocks[0].id, kind: "manual", text: "合写戊\n" },
  ];
  expect((await engine.resolveConflicts(key, snapshot, choices.slice(1))).issue).toBe("invalid");
  expect((await engine.resolveConflicts(key, snapshot, [...choices.slice(0, 4), {id: added.blocks[0].id, kind:"base"}])).issue).toBe("invalid");
  expect((await engine.resolveConflicts(key, snapshot, choices)).state).toBe("synced");
  expect(git(origin, "show", "HEAD:0.md")).toBe("题头\n本机甲\n" + lines + "基线乙\n尾注");
  expect(git(origin, "show", "HEAD:1.md")).toBe("远端丙");
  expect(git(origin, "show", "HEAD:2.md")).toBe("本机丁\n远端丁");
  expect(git(origin, "show", "HEAD:两个 [新增].md")).toBe("合写戊");
}), 30000);

test("冲突确认失败恢复原文与原索引，拒推保留合并提交，普通重试不重复提交", () => fixture(async f => {
  const { engine, a, origin, git, hook, head } = f;
  const { key, snapshot, choices } = await conflict(f);
  const before = head(), local = head(a), index = readFileSync(join(a, ".git/index"));
  const reject = hook(join(a, ".git"), "pre-commit", "exit 1");
  const first = await engine.resolveConflicts(key, snapshot, choices);
  expect(first.state).toBe("failed");
  expect(first.committed).toBeFalse();
  expect(head(a)).toBe(local);
  expect(readFileSync(join(a, ".git/index"))).toEqual(index);
  expect(readFileSync(join(a, "0.md"), "utf8")).toBe(snapshot.files[0].original);
  rmSync(reject);
  const deny = hook(origin, "pre-receive", "exit 1");
  const retry = await engine.resolveConflicts(key, snapshot, choices);
  expect(retry.state).toBe("push");
  expect(retry.committed).toBeTrue();
  expect(head()).toBe(before);
  const merged = head(a);
  expect(git(a, "status", "--porcelain")).toBe("");
  rmSync(deny);
  expect((await engine.run(key)).state).toBe("synced");
  expect(head()).toBe(merged);
  expect((await engine.resolveConflicts(key, snapshot, choices)).committed).toBeFalse();
}), 30000);

test("冲突拒绝无授权、旧插件、未保存编辑、越界快照、残留标记、无关暂存和过期内容", () => fixture(async f => {
  const { a, engine, opts, git, head } = f;
  const { key, snapshot, choices } = await conflict(f);
  const before = head(), local = head(a);
  const run = () => engine.resolveConflicts(key, snapshot, choices);
  expect((await engine.inspectConflicts(undefined)).state).toBe("approval");
  expect((await engine.resolveConflicts(key, snapshot, choices, () => false)).state).toBe("approval");
  opts.legacyEnabled = () => true;
  expect((await run()).state).toBe("legacy");
  opts.legacyEnabled = () => false;
  opts.editorsClean = async () => false;
  expect((await run()).state).toBe("editing");
  opts.editorsClean = async () => true;
  const forged = structuredClone(snapshot);
  forged.files[0].path = "../outside.md";
  expect((await engine.resolveConflicts(key, forged, choices)).issue).toBe("stale");
  expect((await engine.resolveConflicts(key, snapshot, [{id: choices[0].id, kind:"manual", text:"<<<<<<< HEAD\n"}])).issue).toBe("invalid");
  writeFileSync(join(a, "0.md"), "用户另有编辑");
  expect((await run()).issue).toBe("stale");
  expect(readFileSync(join(a, "0.md"), "utf8")).toBe("用户另有编辑");
  writeFileSync(join(a, "0.md"), snapshot.files[0].original);
  writeFileSync(join(a, "2.md"), "新暂存");
  git(a, "add", "2.md");
  expect((await engine.inspectConflicts(key)).issue).toBe("stale");
  expect((await run()).committed).toBeFalse();
  expect(git(a, "show", ":2.md")).toBe("新暂存");
  expect(head()).toBe(before);
  expect(head(a)).toBe(local);
}), 30000);

for (const kind of ["外部合并", "二进制", "删除", "非笔记"] as const) {
  test(kind + "冲突不进入 Air 处理，保留索引与工作区", () => fixture(async f => {
    const { engine, a, b, save, git, head } = f;
    const { key } = await engine.inspect();
    const name = kind === "非笔记" ? "draft.txt" : "0.md";
    if (kind === "删除") {
      rmSync(join(a, name));
      rmSync(join(a, "1.md"));
    }
    else writeFileSync(join(a, name), kind === "二进制" ? "\0本机" : "本机");
    writeFileSync(join(b, name), kind === "二进制" ? "\0远端" : "远端");
    save(b);
    if (kind === "外部合并") {
      git(a, "commit", "-am", "本机提交");
      git(a, "fetch", "origin");
      expect(() => git(a, "-c", "merge.conflictStyle=diff3", "merge", "--no-edit", head())).toThrow();
    } else expect((await engine.run(key)).state).toBe("conflict");
    const index = readFileSync(join(a, ".git/index")), data = readFileSync(join(a, name));
    const preview = await engine.inspectConflicts(key);
    expect(preview.issue).toBe(kind === "外部合并" ? "untrusted" : "unsupported");
    expect(preview.snapshot).toBeUndefined();
    expect(readFileSync(join(a, name))).toEqual(data);
    expect(readFileSync(join(a, ".git/index"))).toEqual(index);
  }), 30000);
}

test("预览后符号链接替换不跟随，失效的 MERGE_HEAD 不接管", () => fixture(async f => {
  const { a, dir, engine } = f;
  const { key, snapshot, choices } = await conflict(f);
  const original = join(dir, "isolated.md"), note = join(a, "0.md");
  renameSync(note, original);
  symlinkSync(original, note);
  const first = await engine.resolveConflicts(key, snapshot, choices);
  expect(first.committed).toBeFalse();
  expect(readFileSync(original, "utf8")).toBe(snapshot.files[0].original);
  rmSync(note);
  renameSync(original, note);
  const merge = join(a, ".git/MERGE_HEAD");
  const previous = readFileSync(merge);
  renameSync(merge, merge + ".prior");
  writeFileSync(merge, previous);
  expect((await engine.inspectConflicts(key)).issue).toBe("stale");
  expect((await engine.resolveConflicts(key, snapshot, choices)).committed).toBeFalse();
}), 30000);

test("无末尾换行的冲突选择保留字节，重开后可读取本机授权现场", () => fixture(async f => {
  const { a, b, engine, opts, save } = f;
  const { key } = await engine.inspect();
  writeFileSync(join(a, "0.md"), "无换行的本机");
  writeFileSync(join(b, "0.md"), "无换行的远端");
  save(b);
  expect((await engine.run(key)).state).toBe("conflict");
  engine.close();
  const other = new SyncEngine(opts);
  try {
    const snapshot = (await other.inspectConflicts(key)).snapshot!;
    const block = snapshot.files[0].blocks[0];
    expect(block.local).toBe("无换行的本机");
    expect(block.remote).toBe("无换行的远端");
    expect(block.base).toBe("0");
    expect(renderConflict(snapshot.files[0], [{id:block.id,kind:"both"}])).toBe("无换行的本机\n无换行的远端");
    expect((await other.resolveConflicts(key, snapshot, [{id:block.id, kind:"remote"}])).state).toBe("synced");
    expect(readFileSync(join(a, "0.md"), "utf8")).toBe("无换行的远端");
  } finally { other.close(); }
}), 30000);

test("冲突等待中换目标或出现新的暂存，确认不得写入；仍可交回用户", () => fixture(async f => {
  const { a, b, engine, git, head, guard, opts } = f;
  const { key, snapshot, choices } = await conflict(f);
  const before = head(), local = head(a);
  let pending!: ReturnType<SyncEngine["resolveConflicts"]>;
  await guard.run("navigation", opts.scope, async () => {
    pending = engine.resolveConflicts(key, snapshot, choices);
    git(a, "remote", "set-url", "origin", b);
  });
  expect((await pending).state).toBe("approval");
  git(a, "remote", "set-url", "origin", f.origin);
  let checks = 0;
  opts.editorsClean = async () => {
    if (++checks === 2) {
      writeFileSync(join(a, "3.md"), "另一进程暂存");
      git(a, "add", "3.md");
    }
    return true;
  };
  const interrupted = await engine.resolveConflicts(key, snapshot, choices);
  expect(interrupted.issue).toBe("stale");
  expect(interrupted.committed).toBeFalse();
  expect(git(a, "show", ":3.md")).toBe("另一进程暂存");
  expect(readFileSync(join(a, "0.md"), "utf8")).toBe(snapshot.files[0].original);
  expect([head(), head(a)]).toEqual([before, local]);
}), 30000);

test("确认途中进程退出先拦截，核对后恢复；本机提交离线重试只推送一次", () => fixture(async f => {
  const { a, opts, guard, engine, head, origin, git } = f;
  const { key, snapshot, choices } = await conflict(f);
  engine.close();
  const program = `
    import { SyncEngine } from "${import.meta.dir}/src/obsidian/sync/engine.ts";
    import { VaultGuard } from "${import.meta.dir}/src/obsidian/vault-guard.ts";
    const options = ${JSON.stringify({ root:a, store:opts.store, scope:opts.scope })};
    const guard = new VaultGuard(() => options.root, ${JSON.stringify(join(f.dir, "guards"))});
    let checks = 0;
    const engine = new SyncEngine({ ...options, guard, legacyEnabled: () => false,
      editorsClean: async () => { if (++checks === 2) process.exit(46); return true; } });
    const key = ${JSON.stringify(key)};
    const { snapshot } = await engine.inspectConflicts(key);
    await engine.resolveConflicts(key, snapshot, ${JSON.stringify(choices)});
  `;
  const child = Bun.spawn([process.execPath, "-e", program], { cwd: import.meta.dir, stderr: "pipe" });
  expect(await child.exited).toBe(46);
  const other = new SyncEngine(opts);
  try {
    expect((await other.inspectConflicts(key)).state).toBe("interrupted");
    expect(readFileSync(join(a, "0.md"), "utf8")).toBe(snapshot.files[0].original);
    guard.acknowledge();
    expect((await other.inspectConflicts(key)).snapshot).toEqual(snapshot);
    renameSync(origin, origin + ".offline");
    const result = await other.resolveConflicts(key, snapshot, choices);
    expect(result.committed).toBeTrue();
    expect(result.state).toBe("push");
    const commit = head(a);
    expect(git(a, "status", "--porcelain")).toBe("");
    renameSync(origin + ".offline", origin);
    expect((await other.run(key)).state).toBe("synced");
    expect(head()).toBe(commit);
  } finally { other.close(); }
}), 30000);

test("同一时间戳内等长改写不被索引缓存漏掉", () => fixture(async f => {
  const { a, engine, git, save, origin } = f;
  const { key } = await engine.inspect();
  git(a, "config", "core.checkStat", "minimal");
  git(a, "config", "core.trustctime", "false");
  const note = join(a, "0.md");
  const sameTime = Math.floor(Date.now() / 1000) - 120;
  writeFileSync(note, "原文");
  utimesSync(note, sameTime, sameTime);
  save(a);
  writeFileSync(note, "改写");
  utimesSync(note, sameTime, sameTime);
  writeFileSync(join(a, "1.md"), "同时修改其他笔记");
  expect((await engine.run(key)).state).toBe("synced");
  expect(git(origin, "show", "HEAD:0.md")).toBe("改写");
  expect(git(origin, "show", "HEAD:1.md")).toBe("同时修改其他笔记");
}), 30000);

test("临时索引生成摘要，含换行的名称不外泄，署名跟随仓库", () => fixture(async f => {
  const { engine, a, origin, git } = f;
  const { key } = await engine.inspect();
  git(a, "config", "user.name", "Local Writer");
  writeFileSync(join(a, "隐私\n标题.md"), "私密");
  writeFileSync(join(a, "a.MD"), "新");
  writeFileSync(join(a, "1.md"), "编辑");
  renameSync(join(a, "2.md"), join(a, "改名.md"));
  const plugin = join(a, ".obsidian/plugins/private");
  mkdirSync(plugin, { recursive: true });
  writeFileSync(join(plugin, "data.json"), "{}");
  expect((await engine.run(key)).state).toBe("synced");
  expect(git(origin, "log", "-1", "--format=%s")).toBe("新增 2 篇笔记，移动 1 篇笔记，更新 1 篇笔记，更新 Obsidian 插件配置");
  expect(git(origin, "log", "-1", "--format=%an|%cn|%ae|%ce")).toBe("Local Writer|Local Writer|air@example.invalid|air@example.invalid");
  writeFileSync(join(plugin, "main.js"), "synthetic");
  expect((await engine.run(key)).state).toBe("synced");
  expect(git(origin, "log", "-1", "--format=%s")).toBe("更新 Obsidian 插件");
}), 30000);

test("空闲检查拉取远端，不空提交，撞上外部写入先交回停笔计时", () => fixture(async f => {
  const { engine, a, b, head, git, save } = f;
  const { key } = await engine.inspect();
  const idle = () => engine.run(key, undefined, true);
  const base = head();
  expect((await idle()).state).toBe("synced");
  expect(head()).toBe(base);
  writeFileSync(join(b, "0.md"), "remote");
  save(b);
  expect((await idle()).state).toBe("synced");
  expect(head(a)).toBe(head(b));
  expect(git(a, "rev-parse", "origin/main")).toBe(head());
  writeFileSync(join(a, "1.md"), "external");
  expect(await idle()).toMatchObject({state:"ready", count:1});
  expect(head(a)).toBe(head(b));
  expect((await engine.run(key)).state).toBe("synced");
  expect(head(a)).toBe(head());
  expect(git(a, "rev-list", "--count", base + "..HEAD")).toBe("2");
}), 30000);
