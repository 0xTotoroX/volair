// [INPUT] 桌面库根路径、旧插件状态与独占执行权。
// [OUTPUT] 可授权的目标、干净索引检查、删除保护及暂存副本。
// [POS] 只接受单仓库 origin/main。临时索引与原索引放在同一卷。
// [PROTOCOL] 外部暂存或异常状态一律停下，只清理本次创建的临时文件。
import { createHash, randomUUID } from "node:crypto";
import {
  existsSync, linkSync, lstatSync, mkdirSync, readFileSync, realpathSync,
  renameSync, unlinkSync, writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { ownerRecord, ownerState } from "../vault-guard";
import { changeSummary } from "./summary";
import { git } from "./git";

export type State = "ready" | "synced" | "busy" | "interrupted" | "legacy" | "other" | "repository"
  | "approval" | "staged" | "abnormal" | "deletions" | "changed" | "editing" | "conflict"
  | "offline" | "push" | "unverified" | "auth" | "stopped" | "failed";

export class Stop extends Error {
  constructor(readonly state: State) { super(state); }
}

function hash(value: string | Buffer) {
  return createHash("sha256").update(value).digest("hex");
}

// 竞争者只在共享 guard 内申请。活实例即使闲置也独占，正常卸载只释放自己的令牌。
export class Executor {
  private readonly token = randomUUID();
  private held?: { file: string; value: string };

  claim(root: string, store: string) {
    mkdirSync(store, { recursive: true, mode: 0o700 });
    const file = join(store, hash(root.normalize("NFC")));
    const state = ownerState(file);
    if (state === "busy") {
      if (this.held?.file === file && readFileSync(file, "utf8") === this.held.value) return;
      throw new Stop("other");
    }
    if (state === "interrupted") {
      // 仅在持有 VaultGuard 时回收，复查期间若换过文件或无法确认失效就保留。
      const before = lstatSync(file);
      if (ownerState(file) !== "interrupted") throw new Stop("other");
      const current = lstatSync(file);
      if (!current.isFile() || current.dev !== before.dev || current.ino !== before.ino) throw new Stop("other");
      unlinkSync(file);
    }
    const value = JSON.stringify({ ...ownerRecord(), token: this.token });
    const temp = file + "." + randomUUID();
    writeFileSync(temp, value, { mode: 0o600, flag: "wx", flush: true });
    try {
      linkSync(temp, file);
      this.held = { file, value };
    } catch (error: any) {
      if (error.code === "EEXIST") throw new Stop("other");
      throw error;
    } finally { unlinkSync(temp); }
  }

  release() {
    const held = this.held;
    this.held = undefined;
    if (!held) return;
    try {
      if (readFileSync(held.file, "utf8") === held.value) unlinkSync(held.file);
    } catch { /* 丢失、损坏或不可读的标记留给下次独占检查。 */ }
  }
}

export class Repository {
  readonly dir: string;
  constructor(readonly root: string) { this.dir = join(root, ".git"); }

  git(...args: string[]) { return git(this.root, args); }
  async head() { return (await this.git("rev-parse", "--verify", "HEAD")).trim(); }

  async target() {
    try {
      const dir = lstatSync(this.dir);
      if (!dir.isDirectory() || !lstatSync(join(this.dir, "config")).isFile()) throw new Stop("repository");
      const top = (await this.git("rev-parse", "--show-toplevel")).replace(/\n$/, "");
      const branch = await this.git("symbolic-ref", "-q", "HEAD");
      const remote = (await this.git("remote", "get-url", "--all", "origin")).trim();
      const push = (await this.git("remote", "get-url", "--push", "--all", "origin")).trim();
      if (realpathSync.native(top) !== this.root || branch !== "refs/heads/main\n" ||
          !remote || remote !== push || /[\r\n\0]/.test(remote) || !/^(?:ssh:\/\/|https:\/\/|file:\/\/|\/|[\w.-]+@[\w.-]+:)/.test(remote)) {
        throw new Stop("repository");
      }
      const key = hash(JSON.stringify([this.root, dir.dev, dir.ino, branch, remote]));
      // 只给用户看目标名称，不回传 URL、用户名或查询参数。
      const destination = remote.replace(/^[^/]*@/, "").replace(/^\w+:\/\/(?:[^/]*@)?/, "").split(/[?#]/)[0];
      return { key, destination, ssh: /^(?:ssh:\/\/|[\w.-]+@)/.test(remote) };
    } catch { throw new Stop("repository"); }
  }

  checkLocks(allowMerge = false) {
    for (const name of ["index.lock", "HEAD.lock", "refs/heads/main.lock", "packed-refs.lock",
      "refs/remotes/origin/main.lock", "config.lock", "rebase-apply", "rebase-merge", "sequencer",
      "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG", "MERGE_AUTOSTASH", "shallow", "commondir"]) {
      if (existsSync(join(this.dir, name))) throw new Stop("abnormal");
    }
    if (!allowMerge && existsSync(join(this.dir, "MERGE_HEAD"))) throw new Stop("conflict");
    if (!lstatSync(join(this.dir, "index")).isFile()) throw new Stop("abnormal");
  }

  async status(index?: string) {
    const raw = await git(this.root, ["status", "--porcelain=v1", "--no-renames", "-z", "-uall"], index);
    return raw.split("\0").filter(Boolean);
  }

  async inspect() {
    this.checkLocks();
    const head = await this.head();
    const entries = (await this.git("ls-files", "-v", "-s", "-z")).split("\0").filter(Boolean);
    if (entries.some(line => line.startsWith("M "))) throw new Stop("conflict");
    if (entries.some(line => !line.startsWith("H ") || line.startsWith("H 160000 "))) throw new Stop("abnormal");
    // 在读取状态之前固定索引。检查之后到复制之前的新暂存同样属于用户。
    const index = hash(readFileSync(join(this.dir, "index")));
    const changes = await this.status();
    if (changes.some(line => ![" ", "?"].includes(line[0]) || line.startsWith(" A"))) throw new Stop("staged");
    return { head, count: changes.length, tracked: entries.length, index };
  }

  // 只统计真正消失的路径，完全相同的改名交给 Git 配对。小库删除约五分之一即停。
  async deletions(tracked: number, refs: string[], index?: string) {
    const raw = await git(this.root, ["diff", "--no-ext-diff", "--find-renames=100%",
      "--diff-filter=D", "--name-only", "-z", ...refs, "--"], index);
    const count = raw.split("\0").length - 1;
    if (count >= Math.min(20, Math.max(1, Math.ceil(tracked / 5)))) throw new Stop("deletions");
  }

  async commit(snapshot: { head: string; tracked: number; index: string }, check: () => Promise<void>) {
    const { head, tracked, index } = snapshot;
    const real = join(this.dir, "index"), temp = join(this.dir, "air-" + randomUUID());
    await check();
    if (hash(readFileSync(real)) !== index) throw new Stop("changed");
    try {
      // 复制旧索引会改变索引时间，让 Git 错过同一时刻写入的等长修改。用已核对的提交重建。
      await git(this.root, ["read-tree", head], temp);
      await check();
      await git(this.root, ["add", "-A", "--", "."], temp);
      await this.deletions(tracked, ["--cached", head], temp);
      const staged = await this.status(temp);
      if (staged.some(line => line[1] !== " " || line.startsWith("??"))) throw new Stop("changed");
      if (!staged.length) return head;
      // 只概括本轮真正准备提交的内容，文件名即使含换行也不会进入标题。
      const subject = changeSummary(await git(this.root, ["diff", "--cached", "--no-ext-diff",
        "--no-textconv", "--name-status", "-z", "--find-renames=100%", head, "--"], temp));
      if ((await git(this.root, ["ls-files", "-s", "-z"], temp)).split("\0").some(s => s.startsWith("160000 "))) {
        throw new Stop("abnormal");
      }
      await check();
      this.checkLocks();
      // 以 Git 自己的 index.lock 排斥外部暂存。加锁后再比原始字节，不覆盖他人的索引。
      const lock = real + ".lock";
      linkSync(temp, lock);
      try {
        if (hash(readFileSync(real)) !== index || await this.head() !== head) throw new Stop("changed");
        await check();
        if ((await this.status(temp)).some(line => line[1] !== " ")) throw new Stop("changed");
        await check();
        await git(this.root, ["commit", "-m", subject], temp);
        renameSync(temp, real);
      } finally { unlinkSync(lock); }
      return await this.head();
    } finally {
      if (existsSync(temp)) unlinkSync(temp);
    }
  }
}
