// [INPUT] 自动生成的样本和临时 Git 用户目录。
// [OUTPUT] 一对克隆、独立裸仓库和同步引擎。
// [POS] 同步与恢复的隔离集成测试共用。
// [PROTOCOL] 不读取实际仓库、账号与全局 Git 配置，结束释放所有者并删除临时目录。
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { VaultGuard } from "./src/obsidian/vault-guard";
import { SyncEngine } from "./src/obsidian/sync/engine";

export type Fixture = ReturnType<typeof setup>;

export async function fixture(work: (fixture: ReturnType<typeof setup>) => Promise<void>) {
  const dir = mkdtempSync(join(tmpdir(), "air-sync-"));
  const home = process.env.HOME;
  try {
    process.env.HOME = dir;
    const f = setup(dir);
    try { await work(f); }
    finally { f.engine.close(); }
  } finally {
    if (home === undefined) delete process.env.HOME;
    else process.env.HOME = home;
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
