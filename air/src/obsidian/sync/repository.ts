// [INPUT] 桌面库根路径、macOS 卷 UUID、仓库目录身份与独占执行权。
// [OUTPUT] 可授权的目标、只读占用检查、索引锁与暂存副本。
// [POS] 只接受单仓库 origin/main。临时索引与原索引放在同一卷。
// [PROTOCOL] 外部暂存或异常状态一律停下，只清理本次创建的临时文件。
import { execFile } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import {
  existsSync, linkSync, lstatSync, mkdirSync, readFileSync, realpathSync,
  renameSync, unlinkSync, writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { promisify } from "node:util";
import { ownerRecord, ownerState } from "../vault-guard";
import { changeSummary } from "./summary";
import { git, GitError, temporaryIO } from "./git";

export type State = "ready" | "synced" | "busy" | "interrupted" | "legacy" | "other" | "repository"
  | "approval" | "volume" | "storage" | "staged" | "abnormal" | "locked" | "temporary" | "changed" | "editing" | "conflict"
  | "offline" | "push" | "unverified" | "auth" | "stopped" | "failed";

export class Stop extends Error {
  constructor(readonly state: State, readonly head?: string) { super(state); }
}

function hash(value: string | Buffer) {
  return createHash("sha256").update(value).digest("hex");
}

const execute = promisify(execFile);

// macOS 重启后可能重新分配设备号。只用它查本次挂载，不把它写进新许可。
async function volumeUUID(path: string) {
  if (process.platform !== "darwin") return;
  const options = { timeout: 5000, maxBuffer: 256 * 1024, encoding: "utf8" as const };
  const device = (await execute("/usr/bin/stat", ["-f", "%Sd", path], options)).stdout.trim();
  if (!/^disk\d+(?:s\d+)*$/.test(device)) return;
  const { stdout } = await execute("/usr/sbin/diskutil", ["info", "-plist", device], options);
  const uuid = /<key>VolumeUUID<\/key>\s*<string>([\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12})<\/string>/i.exec(stdout);
  if (!uuid) throw new Stop("volume");
  return uuid[1].toLowerCase();
}

export function targetKeys(root: string, dir: { dev: bigint; ino: bigint; birthtimeNs: bigint },
  branch: string, remote: string, volume?: string) {
  const legacyKey = hash(JSON.stringify([root, Number(dir.dev), Number(dir.ino), branch, remote]));
  // 无本地磁盘标识的挂载仍严格按旧规则核对，不能把所有未知卷视为同一个卷。
  const key = volume ? hash(JSON.stringify([root, volume, String(dir.ino), String(dir.birthtimeNs), branch, remote])) : legacyKey;
  return { key, legacyKey };
}

// 竞争者只在共享 guard 内申请。活实例即使闲置也独占，正常卸载只释放自己的令牌。
export class Executor {
  private readonly token = randomUUID();
  private held?: { file: string; value: string };

  check(root: string, store: string) {
    const file = join(store, hash(root.normalize("NFC")));
    const state = ownerState(file);
    if (state === "busy" && !(this.held?.file === file && readFileSync(file, "utf8") === this.held.value)) {
      throw new Stop("other");
    }
    return { file, state };
  }

  claim(root: string, store: string) {
    mkdirSync(store, { recursive: true, mode: 0o700 });
    const { file, state } = this.check(root, store);
    if (state === "busy") return; // 本实例仍持有同一个令牌。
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
  private volume?: { dev: bigint; ino: bigint; birthtimeNs: bigint; uuid?: string };
  constructor(readonly root: string) { this.dir = join(root, ".git"); }

  git(...args: string[]) { return git(this.root, args); }
  async head() { return (await this.git("rev-parse", "--verify", "HEAD")).trim(); }

  async target() {
    try {
      const dir = lstatSync(this.dir, { bigint: true });
      if (!dir.isDirectory() || !lstatSync(join(this.dir, "config")).isFile()) throw new Stop("repository");
      // 同一会话会反复复核目标，只有挂载或目录身份不同才重新查询卷。
      let volume = this.volume;
      if (volume?.dev !== dir.dev || volume.ino !== dir.ino || volume.birthtimeNs !== dir.birthtimeNs) {
        const uuid = await volumeUUID(this.dir).catch(() => { throw new Stop("volume"); });
        volume = { dev: dir.dev, ino: dir.ino, birthtimeNs: dir.birthtimeNs, uuid };
      }
      const top = (await this.git("rev-parse", "--show-toplevel")).replace(/\n$/, "");
      const branch = await this.git("symbolic-ref", "-q", "HEAD");
      const remote = (await this.git("remote", "get-url", "--all", "origin")).trim();
      const push = (await this.git("remote", "get-url", "--push", "--all", "origin")).trim();
      if (realpathSync.native(top) !== this.root || branch !== "refs/heads/main\n" ||
          !remote || remote !== push || /[\r\n\0]/.test(remote) || !/^(?:ssh:\/\/|https:\/\/|file:\/\/|\/|[\w.-]+@[\w.-]+:)/.test(remote)) {
        throw new Stop("repository");
      }
      const after = lstatSync(this.dir, { bigint: true });
      if (dir.dev !== after.dev || dir.ino !== after.ino || dir.birthtimeNs !== after.birthtimeNs) throw new Stop("repository");
      this.volume = volume;
      const keys = targetKeys(this.root, dir, branch, remote, volume.uuid);
      // 只给用户看目标名称，不回传 URL、用户名或查询参数。
      const destination = remote.replace(/^[^/]*@/, "").replace(/^\w+:\/\/(?:[^/]*@)?/, "").split(/[?#]/)[0];
      return { ...keys, destination, ssh: /^(?:ssh:\/\/|[\w.-]+@)/.test(remote) };
    } catch (error) {
      if (error instanceof Stop || temporaryIO(error) ||
          (error instanceof GitError && ["temporary", "locked", "auth"].includes(error.kind))) throw error;
      throw new Stop("repository");
    }
  }

  checkLocks(allowMerge = false) {
    for (const name of ["index.lock", "HEAD.lock", "refs/heads/main.lock", "packed-refs.lock",
      "refs/remotes/origin/main.lock", "config.lock", "shallow.lock"]) {
      if (existsSync(join(this.dir, name))) throw new Stop("locked");
    }
    for (const name of ["rebase-apply", "rebase-merge", "sequencer",
      "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG", "MERGE_AUTOSTASH", "shallow", "commondir"]) {
      if (existsSync(join(this.dir, name))) throw new Stop("abnormal");
    }
    if (!allowMerge && existsSync(join(this.dir, "MERGE_HEAD"))) throw new Stop("conflict");
    if (!lstatSync(join(this.dir, "index"), { throwIfNoEntry: false })?.isFile()) throw new Stop("abnormal");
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
    if (changes.some(line => ![" ", "?"].includes(line[0]) || line.startsWith(" A"))) throw new Stop("staged", head);
    return { head, count: changes.length, index };
  }

  // 检查与创建之间仍可能被其他工具抢先。只清理自己创建的锁，不按锁的年龄判断所有权。
  async withIndexLock(index: string, work: (assertHeld: () => void) => Promise<void>) {
    const lock = join(this.dir, "index.lock");
    const source = lstatSync(index, { bigint: true });
    try { linkSync(index, lock); }
    catch (error: any) {
      if (error.code === "EEXIST") throw new Stop("locked");
      throw error;
    }
    const held = () => {
      const current = lstatSync(lock, { bigint: true, throwIfNoEntry: false });
      return current && current.dev === source.dev && current.ino === source.ino;
    };
    const assertHeld = () => { if (!held()) throw new Stop("abnormal"); };
    try { await work(assertHeld); }
    finally { if (held()) unlinkSync(lock); }
  }

  async commit(snapshot: { head: string; index: string }, check: () => Promise<void>) {
    const { head, index } = snapshot;
    const real = join(this.dir, "index"), temp = join(this.dir, "air-" + randomUUID());
    await check();
    if (hash(readFileSync(real)) !== index) throw new Stop("changed");
    try {
      // 复制旧索引会改变索引时间，让 Git 错过同一时刻写入的等长修改。用已核对的提交重建。
      await git(this.root, ["read-tree", head], temp);
      await check();
      await git(this.root, ["add", "-A", "--", "."], temp);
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
      await this.withIndexLock(temp, async assertHeld => {
        if (hash(readFileSync(real)) !== index || await this.head() !== head) throw new Stop("changed");
        await check();
        if ((await this.status(temp)).some(line => line[1] !== " ")) throw new Stop("changed");
        await check();
        if (hash(readFileSync(real)) !== index) throw new Stop("changed");
        assertHeld();
        await git(this.root, ["commit", "-m", subject], temp);
        assertHeld();
        renameSync(temp, real);
      });
      return await this.head();
    } finally {
      if (existsSync(temp)) unlinkSync(temp);
    }
  }
}
