// [INPUT] 本机偏好、编辑事件与一次性同步引擎。
// [OUTPUT] 待同步状态、停笔与最长等待时间、空闲检查和断线重试。
// [POS] 每个功能生命周期一份，宿主负责事件与本机存储。
// [PROTOCOL] 自动运行须有目标一致的本机许可。升级旧许可不改变模式，不恢复已撤销的许可。
import { Activity, networkFailure } from "./activity";
import type { ConflictChoice, ConflictResult, ConflictSnapshot } from "./conflicts";
import type { Report, SyncEngine } from "./engine";

type Mode = "manual" | "auto" | "paused";
type Permission = { key: string; mode: Mode };
type Local = { read(): unknown; write(value: Permission | null): void };
type Engine = Pick<SyncEngine, "inspect" | "run" | "close">
  & Partial<Pick<SyncEngine, "inspectConflicts" | "resolveConflicts">>;

const minute = 60_000;
const quiet = minute, maximum = 15 * minute, idle = 10 * minute;
type Batch = { first: number; last: number };
type Trigger = "edit" | "idle" | "retry";
export type Clock = { now(): number; after(ms: number, work: () => void): () => void };
const systemClock: Clock = {
  now: () => Date.now(),
  after(ms, work) {
    const timer = setTimeout(work, ms);
    return () => clearTimeout(timer);
  },
};

export function permission(raw: unknown): Permission | undefined {
  if (!raw || typeof raw !== "object") return;
  const { key, mode } = raw as Permission;
  if (typeof key === "string" && /^[a-f0-9]{64}$/.test(key) && ["manual", "auto", "paused"].includes(mode)) {
    return { key, mode };
  }
}

export class Session {
  readonly activity: Activity;
  report?: Report;
  target?: Pick<Report, "key" | "destination">;
  busy?: "reading" | "running";
  next?: number;
  last?: number;
  trigger?: Trigger;
  private timer?: () => void;
  private batch?: Batch;
  private retryAt = 0;
  private reconnected = false;
  private version = 0;
  private count?: number;
  private verifiedHead?: string;
  private stopCount?: () => void;
  private failures = 0;
  private halted = false;
  private closed = false;

  constructor(private engine: Engine, private local: Local, private update: () => void, private clock: Clock = systemClock) {
    this.activity = new Activity(clock, update);
  }

  get permit() { return permission(this.local.read()); }

  private cancel() {
    this.timer?.();
    this.timer = undefined;
    this.trigger = undefined;
    this.next = undefined;
  }

  private clearCount() {
    this.version++;
    this.stopCount?.();
    this.stopCount = undefined;
    this.count = undefined;
  }

  close() {
    this.clearCount();
    this.closed = true;
    this.activity.reset();
    this.cancel();
    this.engine.close();
  }

  set(mode?: Mode) {
    if (this.closed || this.busy) return;
    const key = mode === "manual" ? this.target?.key : this.permit?.key;
    if (mode && !key) return;
    this.activity.reset();
    this.local.write(mode && key ? { mode, key } : null);
    this.clearCount();
    this.batch = undefined;
    this.retryAt = 0;
    this.reconnected = false;
    this.cancel();
    this.failures = 0;
    this.halted = false;
    if (!mode) {
      this.activity.recent.length = 0;
      this.verifiedHead = undefined;
      this.target = this.report = this.last = undefined;
      void this.inspect();
      return;
    }
    this.update();
    if (mode === "auto") void this.run(true);
  }

  async inspect() {
    if (this.closed || this.busy) return;
    this.busy = "reading";
    this.update();
    const version = this.version;
    const result = await this.engine.inspect();
    if (this.closed) return;
    this.busy = undefined;
    this.target = result.state === "ready" ? result : undefined;
    const permit = this.permit;
    this.report = result.key && permit && permit.key !== result.key && permit.key !== result.legacyKey
      ? { state: "approval" } : result;
    if (version === this.version && this.report.state === "ready" && this.batch) this.count = result.count;
    this.update();
  }

  get pendingText() {
    if (!this.batch || this.halted || this.busy || !this.permit) return;
    if (this.report && !["synced", "ready", "changed", "editing"].includes(this.report.state)) return;
    return this.count ? this.count + " 项待同步" : "待同步";
  }

  // 编辑器事件先撤下旧成功读数。落盘后才合并读取一次 Git 状态，不按按键启动子进程。
  edited(saved = false) {
    if (this.closed || this.halted || !this.permit) return;
    const now = this.clock.now();
    const first = this.batch?.first ?? now;
    this.batch = { first, last: now };
    if (this.permit?.mode === "auto") this.activity.pending(first);
    this.clearCount();
    if (this.report?.state === "synced" || this.report?.state === "ready") this.report = undefined;
    if (this.busy !== "running") this.plan();
    if (saved && !this.busy && !this.retryAt && this.permit?.mode === "auto") {
      this.queueCount();
    }
    this.update();
  }

  private queueCount() {
    const version = this.version;
    this.stopCount = this.clock.after(1500, () => { void this.readCount(version); });
  }

  private async readCount(version: number) {
    if (this.closed || this.busy || version !== this.version || !this.batch) return;
    const result = await this.engine.inspect(true);
    if (this.closed || this.busy || version !== this.version || !this.batch) return;
    const permit = this.permit;
    if (result.state === "ready" && permit && (result.key === permit.key || result.legacyKey === permit.key)) {
      this.count = result.count;
      // 撤销编辑或远端合并引起的落盘通知。只有上次核对过的同一提交才可恢复原读数。
      if (result.count === 0 && result.head && result.head === this.verifiedHead && !this.report &&
          this.trigger === "edit") {
        this.batch = undefined;
        this.activity.reset();
        this.report = { state: "synced", head: result.head, count: 0 };
        this.schedule(Math.max(this.clock.now(), (this.last ?? 0) + idle), "idle");
      }
      this.update();
    }
  }

  private plan() {
    if (this.closed || this.halted || this.permit?.mode !== "auto") return;
    if (this.batch) {
      const due = Math.min(this.batch.last + quiet, this.batch.first + maximum);
      this.schedule(Math.max(this.retryAt, due), this.retryAt ? "retry" : "edit");
    } else if (this.retryAt) this.schedule(this.retryAt, "retry");
    else this.schedule(this.clock.now() + idle, "idle");
  }

  private schedule(at: number, trigger: Trigger) {
    if (this.next === at && this.trigger === trigger) return;
    this.cancel();
    this.next = at;
    this.trigger = trigger;
    this.timer = this.clock.after(Math.max(0, at - this.clock.now()), () => {
      this.cancel();
      void this.run(true, trigger === "idle");
    });
  }

  online() {
    if (this.closed || this.halted || this.permit?.mode !== "auto") return;
    if (this.busy === "running") { this.reconnected = true; return; }
    if (!this.failures) return;
    this.failures = 0;
    this.retryAt = 0;
    void this.run(true);
  }

  async run(automatic = false, idleCheck = false) {
    if (this.closed) return;
    const permit = this.permit;
    if (!permit || (automatic && (permit.mode !== "auto" || this.halted))) return;
    if (this.busy) {
      if (automatic && this.busy === "reading") {
        this.schedule(this.clock.now() + 5000, idleCheck ? "idle" : "retry");
        this.update();
      }
      return;
    }
    this.cancel();
    this.clearCount();
    this.retryAt = 0;
    this.reconnected = false;
    // 在途期间的新编辑属于下一批，不能被本次回执覆盖。
    const previous = this.batch;
    this.batch = undefined;
    this.busy = "running";
    this.update();
    const result = await this.engine.run(permit.key, () => {
      const current = this.permit;
      return current?.key === permit.key && (!automatic || current.mode === "auto");
    }, idleCheck);
    if (!this.closed) this.finish(result, previous);
  }

  async inspectConflicts(): Promise<ConflictResult> {
    return this.conflicts();
  }

  async resolveConflicts(snapshot: ConflictSnapshot, choices: readonly ConflictChoice[]): Promise<ConflictResult> {
    return this.conflicts({ snapshot, choices });
  }

  private async conflicts(request?: { snapshot: ConflictSnapshot; choices: readonly ConflictChoice[] }): Promise<ConflictResult> {
    if (this.closed) return { state: "stopped" };
    if (this.busy) return { state: "busy" };
    const key = this.permit?.key;
    if (!key) return { state: "approval" };
    if (request) {
      this.cancel();
      this.clearCount();
      this.retryAt = 0;
      this.reconnected = false;
    }
    this.busy = request ? "running" : "reading";
    this.update();
    const permitted = () => this.permit?.key === key;
    const result: ConflictResult = (request
      ? await this.engine.resolveConflicts?.(key, request.snapshot, request.choices, permitted)
      : await this.engine.inspectConflicts?.(key, permitted)) ?? { state: "failed" as const };
    if (this.closed) return { state: "stopped", committed: result.committed };
    if (request) this.finish(result);
    else { this.busy = undefined; this.update(); }
    return result;
  }

  private finish(result: Report, previous?: Batch) {
    this.busy = undefined;
    this.report = result;
    const auto = this.permit?.mode === "auto";
    this.activity.record(result, auto);
    this.halted = false;
    const now = this.clock.now();
    if (result.state === "synced") {
      const permit = this.permit;
      if (permit && result.key && result.legacyKey === permit.key) {
        try { this.local.write({ mode: permit.mode, key: result.key }); }
        catch { /* 远端已核对，仍按保存的许可执行，下次成功时再升级。 */ }
      }
      this.last = now;
      this.verifiedHead = result.head;
      this.failures = 0;
      if (this.batch) {
        this.report = undefined;
        if (auto) {
          this.activity.pending(this.batch.first);
          this.queueCount();
        }
      }
    } else if (auto) {
      if (networkFailure(result.state)) {
        this.retryAt = now + Math.min(maximum, minute * 2 ** this.failures++);
        if (this.reconnected) { this.online(); return; }
      } else if (result.state === "ready") {
        // 空闲检查发现没有经过编辑器的本地修改。
        this.batch ??= { first: now, last: now };
        this.count = result.count;
      } else if (["busy", "editing", "changed", "volume"].includes(result.state)) {
        if (previous) this.batch = { first: previous.first, last: this.batch?.last ?? previous.last };
        this.retryAt = now + (result.state === "busy" ? 10_000 : minute);
      } else {
        this.cancel();
        this.halted = true;
      }
    }
    this.plan();
    this.update();
  }

  get suspended() { return this.halted; }
}
