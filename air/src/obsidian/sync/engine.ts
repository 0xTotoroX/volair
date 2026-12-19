// [INPUT] 本机确认的目标指纹、库路径、宿主存盘检查、共享互斥与生命周期。
// [OUTPUT] 只读复查执行权、仓库及索引，或进行一次完整同步。成功回读后可升级匹配的旧许可。
// [POS] 手动、启动、编辑、空闲与重试的唯一写入口。
// [PROTOCOL] 所有写入均在 guard.run 内，失败不重置、不强推，不以本地跟踪引用冒充远端。
import { realpathSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { VaultBusy, type VaultGuard } from "../vault-guard";
import { ConflictError, type ConflictChoice, type ConflictResult, type ConflictSnapshot } from "./conflicts";
import { commitMerge, readMerge, rememberMerge } from "./merge";
import { GitError, temporaryIO } from "./git";
import { RemoteTransport, retryRead } from "./transport";
import { Executor, Repository, Stop, type State } from "./repository";

type Options = {
  root: string;
  guard: VaultGuard;
  scope: { readonly active: boolean };
  editorsClean: () => Promise<boolean>;
  legacyEnabled: () => boolean;
  store?: string;
};

export type Report = {
  state: State;
  key?: string;
  legacyKey?: string;
  destination?: string;
  count?: number;
  conflictNotes?: number;
  pending?: boolean;
  head?: string;
};

function reason(error: unknown): State {
  if (error instanceof VaultBusy) return error.state === "interrupted" ? "interrupted" : "busy";
  if (error instanceof Stop) return error.state;
  if (error instanceof GitError && (error.kind === "auth" || error.kind === "locked" || error.kind === "temporary")) {
    return error.kind;
  }
  if (temporaryIO(error)) return "temporary";
  return "failed";
}

function failure(error: unknown): Report {
  return error instanceof Stop && error.head ? { state: error.state, head: error.head } : { state: reason(error) };
}

export class SyncEngine {
  private readonly owner = new Executor();
  private repository?: Repository;
  private readonly store: string;
  private transport?: RemoteTransport;
  private running = false;
  private closed = false;
  private permitted?: () => boolean;

  constructor(private readonly options: Options) {
    this.store = options.store ?? join(homedir(), "Library/Application Support/Volair/sync-executors");
  }

  private get repo() {
    // 挂载尚未就绪时保留会话，后续可复查。首次成功解析后不跟随路径重定向。
    try { return this.repository ??= new Repository(realpathSync.native(this.options.root)); }
    catch { throw new Stop("repository"); }
  }

  close() {
    this.closed = true;
    if (!this.running) this.owner.release();
  }

  private active() {
    if (this.closed || !this.options.scope.active) throw new Stop("stopped");
    if (this.permitted && !this.permitted()) throw new Stop("approval");
    let root: string;
    try { root = realpathSync.native(this.options.root); }
    catch { throw new Stop("repository"); }
    if (root !== this.repo.root) throw new Stop("repository");
    if (this.options.legacyEnabled()) throw new Stop("legacy");
  }

  async inspect(checkEditors = false): Promise<Report> {
    try {
      this.active();
      const state = this.options.guard.state();
      if (state !== "idle") throw new VaultBusy(state);
      this.owner.check(this.repo.root, this.store);
      const target = await this.repo.target();
      const { count, head } = await this.repo.inspect();
      if (checkEditors && !count && !await this.options.editorsClean()) throw new Stop("editing");
      this.active();
      return { state: "ready", ...target, count, head };
    } catch (error) { return failure(error); }
  }

  run(key: string | undefined, permitted?: () => boolean, idle = false): Promise<Report> {
    return this.exclusive(key, permitted, target => this.sync(target, idle));
  }

  inspectConflicts(key: string | undefined, permitted?: () => boolean): Promise<ConflictResult> {
    return this.exclusive(key, permitted, async target => {
      const { snapshot } = await readMerge(this.repo, this.store, target);
      await this.validate(target);
      return { state: "conflict", snapshot };
    });
  }

  async resolveConflicts(key: string | undefined, snapshot: ConflictSnapshot,
    choices: readonly ConflictChoice[], permitted?: () => boolean): Promise<ConflictResult> {
    const selected = choices.map(choice => ({ ...choice }));
    let committed = false;
    const result = await this.exclusive(key, permitted, async target => {
      const check = async () => {
        this.active();
        if (!await this.options.editorsClean()) throw new Stop("editing");
        await this.validate(target);
      };
      const head = await commitMerge(this.repo, this.store, target, snapshot, selected, check, () => { committed = true; });
      return this.publish(target, head, true, true);
    });
    return { ...result, committed };
  }

  private async exclusive(key: string | undefined, permitted: (() => boolean) | undefined,
    work: (target: string) => Promise<ConflictResult>): Promise<ConflictResult> {
    if (this.running) return { state: "busy" };
    this.running = true;
    this.permitted = permitted;
    try {
      this.active();
      if (!key) throw new Stop("approval");
      const { guard, scope } = this.options;
      const result = await guard.run("git", scope, async () => {
        this.active();
        const target = await this.validate(key);
        this.owner.claim(this.repo.root, this.store);
        this.transport = new RemoteTransport(this.repo.root, target.ssh);
        try {
          const result = await work(key);
          // 有合并现场时保留旧指纹对应的凭据，直到远端确认同步成功。
          if (result.state === "synced" && key !== target.key) {
            return { ...result, key: target.key, legacyKey: key };
          }
          return result;
        } finally {
          await this.transport.close();
          this.transport = undefined;
        }
      });
      this.active();
      return result;
    } catch (error) {
      if (error instanceof ConflictError) return { state: "conflict", issue: error.issue };
      return failure(error);
    } finally {
      this.running = false;
      this.permitted = undefined;
      if (this.closed) this.owner.release();
    }
  }

  private async validate(key: string) {
    this.active();
    const target = await this.repo.target();
    if (target.key !== key && target.legacyKey !== key) throw new Stop("approval");
    this.active();
    return target;
  }

  private async clean(key: string, head: string, afterMerge = false) {
    await this.validate(key);
    this.repo.checkLocks();
    // 合并可能先更新磁盘，随后宿主才刷新打开的笔记。只在这里短暂等候，绝不替编辑器存盘。
    const deadline = performance.now() + (afterMerge ? 1500 : 0);
    while (!await this.options.editorsClean()) {
      this.active();
      const remaining = deadline - performance.now();
      if (remaining <= 0) throw new Stop("editing");
      await new Promise(resolve => setTimeout(resolve, Math.min(100, remaining)));
      await this.validate(key);
      this.repo.checkLocks();
    }
    this.active();
    const current = await this.repo.inspect();
    if (current.head !== head || current.count) throw new Stop("changed");
    await this.validate(key);
  }

  private async network(key: string, state: "offline" | "push" | "unverified", ...args: string[]) {
    this.active();
    const send = () => {
      this.active();
      if (!this.transport) throw new Stop("stopped");
      return this.transport.run(args);
    };
    try {
      return await (state === "push" ? send() : retryRead(send, async () => { await this.validate(key); }));
    }
    catch (error) {
      if (error instanceof GitError && ["failed", "timeout", "transient"].includes(error.kind)) throw new Stop(state);
      throw error;
    }
  }

  private async verify(key: string, head: string) {
    const actual = await this.network(key, "unverified", "ls-remote", "--exit-code", "--refs", "origin", "refs/heads/main");
    if (actual.trim() !== head + "\trefs/heads/main") throw new Stop("unverified");
  }

  private async trackingHead() {
    return (await this.repo.git("rev-parse", "--verify", "refs/remotes/origin/main^{commit}")).trim();
  }

  private async fetchMain(key: string) {
    // 仅更新 origin/main，忽略仓库自定义映射，并保留其他工具的 FETCH_HEAD。
    await this.network(key, "offline", "fetch", "--no-tags", "--no-prune", "--no-recurse-submodules",
      "--no-write-fetch-head", "--refmap=", "origin", "refs/heads/main:refs/remotes/origin/main");
    return this.trackingHead();
  }

  private async sync(key: string, idle: boolean): Promise<Report> {
    const repo = this.repo;
    const local = await repo.inspect();
    let head = local.head;
    // 空闲检查恰好撞上未通知的本地写入时，交回停笔计时，不提前提交。
    if (idle && local.count) return { state: "ready", count: local.count, head };
    if (local.count) {
      head = await repo.commit(local, async () => {
        this.active();
        if (!await this.options.editorsClean()) throw new Stop("editing");
        await this.validate(key);
      });
    }

    await this.clean(key, head);
    let remote: string;
    try { remote = await this.fetchMain(key); }
    catch (error) {
      if (local.count && error instanceof Stop && error.state === "offline") return { state: "offline", pending: true };
      throw error;
    }
    let merged = false;
    if (remote !== head) {
      const base = (await repo.git("merge-base", head, remote)).trim();
      if (base !== remote) {
        // 其他 Git 也可能更新跟踪引用。合并前再核对远端。
        await this.validate(key);
        await this.verify(key, remote);
        const incoming = await repo.git("ls-tree", "-r", "-z", remote);
        if (incoming.split("\0").some(entry => entry.startsWith("160000 "))) throw new Stop("abnormal");
        await this.clean(key, head);
        try {
          await repo.git("-c", "branch.main.mergeOptions=", "-c", "merge.conflictStyle=diff3",
            "merge", "--strategy=ort", "--ff", "--no-edit", "--no-autostash", "--no-overwrite-ignore",
            "-m", "合并远端更新", remote);
        } catch (error) {
          this.active();
          const conflictNotes = await rememberMerge(repo, this.store, key, head, remote, async () => { await this.validate(key); });
          if (conflictNotes) {
            repo.checkLocks(true);
            return { state: "conflict", conflictNotes };
          }
          repo.checkLocks(); // 未完成的合并保留双方版本和冲突现场。
          throw error;
        }
        merged = true;
        head = await repo.head();
      }
    }

    return this.publish(key, head, head !== remote, merged);
  }

  private async publish(key: string, head: string, push: boolean, merged: boolean): Promise<Report> {
    await this.clean(key, head, merged);
    if (push) {
      await this.network(key, "push", "-c", "remote.origin.mirror=false", "push", "--no-follow-tags",
        "--no-recurse-submodules", "origin", head + ":refs/heads/main");
    }
    await this.validate(key);
    await this.verify(key, head);
    // 自定义映射下推送成功也可能未更新 origin/main。重新拉取，不自行改写引用。
    if (await this.trackingHead() !== head) {
      await this.validate(key);
      if (await this.fetchMain(key) !== head) throw new Stop("unverified");
    }
    await this.clean(key, head);
    return { state: "synced", head, count: 0 };
  }
}
