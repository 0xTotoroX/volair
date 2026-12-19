// [INPUT] 本机偏好、编辑事件与一次性同步引擎。
// [OUTPUT] 单一到期任务，区分停笔、空闲、重试与保护期间的只读复查。唤醒后补执行已到期任务。
// [POS] 每个功能生命周期一份，宿主负责事件与本机存储。
// [PROTOCOL] 自动运行须有目标一致的本机许可。升级旧许可不改变模式，不恢复已撤销的许可。
import { Activity, networkFailure } from "./activity";
import type { ConflictChoice, ConflictResult, ConflictSnapshot } from "./conflicts";
import type { Report, SyncEngine } from "./engine";
import { recovery } from "./recovery";

type Mode = "manual" | "auto" | "paused";
type Permission = { key: string; mode: Mode };
type Local = { read(): unknown; write(value: Permission | null): void };
type Engine = Pick<SyncEngine, "inspect" | "run" | "close">
  & Partial<Pick<SyncEngine, "inspectConflicts" | "resolveConflicts">>;

const minute = 60_000;
const quiet = minute, maximum = 15 * minute, idle = 10 * minute;
type Batch = { first: number; last: number };
type Trigger = "edit" | "idle" | "retry" | "review";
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
  private due?: number;
  get next() { return this.trigger === "review" ? undefined : this.due; }
  get reviewAt() { return this.trigger === "review" ? this.due : undefined; }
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
  private delays = 0;
  private blocked?: { reason: Report; key: string };
  needsClean = false;
  private halted = false;
  private closed = false;

  constructor(private engine: Engine, private local: Local, private render: () => void, private clock: Clock = systemClock) {
    this.activity = new Activity(clock, () => this.update());
  }

  private update() {
    // 面板或系统通知重绘失败不得使在途标志、重试计时永远卡住。
    try { this.render(); }
    catch { console.warn("Air Git 状态显示失败"); }
  }

  // undefined 表示没有有效许可。读取失败单列，不能据此授权、撤权或丢掉下一次检查。
  private access() {
    try { return permission(this.local.read()); }
    catch { return "unavailable" as const; }
  }

  get permit() {
    const access = this.access();
    return access === "unavailable" ? undefined : access;
  }

  private cancel() {
    this.timer?.();
    this.timer = undefined;
    this.trigger = undefined;
    this.due = undefined;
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
    this.delays = 0;
    this.blocked = undefined;
    this.needsClean = false;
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
    let result: Report;
    try { result = await this.engine.inspect(); }
    catch { result = { state: "temporary" }; }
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
    if (this.closed || this.halted) return;
    const permit = this.permit;
    if (!permit) return;
    const now = this.clock.now();
    const first = this.batch?.first ?? now;
    this.batch = { first, last: now };
    if (permit.mode === "auto") this.activity.pending(first);
    this.clearCount();
    if (this.report?.state === "synced" || this.report?.state === "ready") this.report = undefined;
    if (permit.mode === "auto" && this.busy !== "running") this.plan();
    if (saved && !this.busy && !this.retryAt && permit.mode === "auto") {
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
    let result: Report;
    try { result = await this.engine.inspect(true); }
    catch { return; } // 计数失败不阻止已经排定的同步。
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
    if (this.closed || this.halted) return;
    if (this.batch) {
      const due = Math.min(this.batch.last + quiet, this.batch.first + maximum);
      this.schedule(Math.max(this.retryAt, due), this.retryAt ? "retry" : "edit");
    } else if (this.retryAt) this.schedule(this.retryAt, "retry");
    else this.schedule(this.clock.now() + idle, "idle");
  }

  private schedule(at: number, trigger: Trigger) {
    if (this.due === at && this.trigger === trigger) return;
    this.cancel();
    this.due = at;
    this.trigger = trigger;
    const cancel = this.clock.after(Math.max(0, at - this.clock.now()), () => {
      if (this.timer === cancel) void this.wake();
    });
    this.timer = cancel;
  }

  // 睡眠期间或窗口挂起时计时器可能延后。只消费当前到期的一个任务。
  async wake() {
    if (this.closed || this.due === undefined || !this.trigger) return;
    const at = this.due, trigger = this.trigger;
    if (this.clock.now() < at) {
      this.cancel();
      this.schedule(at, trigger);
      return;
    }
    this.cancel();
    if (this.busy) {
      if (this.busy === "reading") this.schedule(this.clock.now() + 5000, trigger);
      return;
    }
    if (trigger === "review") await this.review();
    else await this.run(true, trigger === "idle");
  }

  private deferReview() {
    const delay = Math.min(minute, 10_000 * 2 ** this.delays++);
    this.schedule(this.clock.now() + delay, "review");
    this.update();
  }

  private async review() {
    const block = this.blocked;
    if (!block) return;
    const allowed = () => {
      const permit = this.access();
      if (permit === "unavailable") {
        this.deferReview();
        return false;
      }
      if (permit?.mode === "auto" && permit.key === block.key) return true;
      this.update();
      return false;
    };
    if (!allowed()) return;
    this.busy = "reading";
    this.update();
    let result: Report;
    try { result = await this.engine.inspect(true); }
    catch { result = { state: "temporary" }; }
    if (this.closed) return;
    this.busy = undefined;
    if (!allowed()) return;
    this.needsClean = false;
    if (result.state === "ready" && result.key !== block.key && result.legacyKey !== block.key) {
      result = { state: "approval" };
    }
    if (result.state !== "ready") {
      // 复查碰上短锁不能丢掉之前的保护原因，也不能把短锁变成一次写入重试。
      const action = recovery[result.state];
      if (action === "review" || action === "stop") {
        this.report = result;
        this.activity.waiting(result.state);
        if (action === "stop") {
          this.blocked = undefined;
          this.update();
          return;
        }
        if (result.state === "conflict" || result.state === "abnormal" ||
            (result.state === "staged" && !["conflict", "abnormal"].includes(block.reason.state))) block.reason = result;
      }
      this.deferReview();
      return;
    }
    const prior = block.reason;
    // 仅取消暂存不代表用户同意把它重新提交。外部合并或变基也必须先有干净的现场。
    if (result.count && (prior.state === "conflict" || prior.state === "abnormal" ||
        (prior.state === "staged" && (!prior.head || result.head === prior.head)))) {
      this.needsClean = true;
      this.report = result;
      this.deferReview();
      return;
    }
    this.blocked = undefined;
    this.halted = false;
    this.delays = 0;
    this.activity.clearIssue();
    this.report = result;
    if (result.count) {
      // 保护期间的编辑重新等停笔，不把复查当成手动同步。
      const now = this.clock.now();
      this.batch = { first: now, last: now };
      this.count = result.count;
      this.activity.pending(now);
      this.plan();
      this.update();
    } else {
      await this.run(true, true);
    }
  }

  online() {
    if (this.closed || this.halted || this.permit?.mode !== "auto") return;
    if (this.busy === "running") { this.reconnected = true; return; }
    if (!this.failures) return;
    this.failures = 0;
    this.retryAt = 0;
    if (this.batch) {
      this.plan();
      this.update();
      return;
    }
    void this.run(true);
  }

  async run(automatic = false, idleCheck = false) {
    if (this.closed) return;
    const permit = this.access();
    if (permit === "unavailable") {
      if (this.halted || this.busy) return;
      this.report = { state: "storage" };
      if (automatic) this.schedule(this.clock.now() + minute, "retry");
      this.update();
      return;
    }
    if (this.report?.state === "storage") {
      this.report = undefined;
      this.update();
    }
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
    let result: Report, unreadable = false;
    try {
      result = await this.engine.run(permit.key, () => {
        const current = this.access();
        if (current === "unavailable") { unreadable = true; return false; }
        return current?.key === permit.key && (!automatic || current.mode === "auto");
      }, idleCheck);
    } catch { result = { state: "failed" }; }
    if (this.closed) return;
    if (result.state === "approval" && unreadable) result = { state: "storage" };
    this.finish(result, permit, previous);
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
    const permit = this.permit;
    if (!permit) return { state: "approval" };
    const { key } = permit;
    if (request) {
      this.cancel();
      this.clearCount();
      this.retryAt = 0;
      this.reconnected = false;
    }
    this.busy = request ? "running" : "reading";
    this.update();
    const permitted = () => this.permit?.key === key;
    let result: ConflictResult;
    try {
      result = (request
        ? await this.engine.resolveConflicts?.(key, request.snapshot, request.choices, permitted)
        : await this.engine.inspectConflicts?.(key, permitted)) ?? { state: "failed" as const };
    } catch { result = { state: "failed" }; }
    if (this.closed) return { state: "stopped", committed: result.committed };
    if (request) this.finish(result, permit);
    else { this.busy = undefined; this.update(); }
    return result;
  }

  private finish(result: Report, started: Permission, previous?: Batch) {
    this.busy = undefined;
    this.report = result;
    const current = this.access();
    const permit = current === "unavailable" ? undefined : current;
    // 这里仅决定是否保留计时。到期后重新读取许可，每次写入前还会核对。
    const auto = current === "unavailable" ? started.mode === "auto"
      : current?.mode === "auto" && current.key === started.key;
    this.activity.record(result, auto);
    this.halted = false;
    this.blocked = undefined;
    this.needsClean = false;
    if (!networkFailure(result.state)) this.failures = 0;
    if (result.state !== "locked" && result.state !== "busy") this.delays = 0;
    const now = this.clock.now();
    if (result.state === "synced") {
      if (permit && result.key && result.legacyKey === permit.key) {
        try { this.local.write({ mode: permit.mode, key: result.key }); }
        catch { /* 远端已核对，仍按保存的许可执行，下次成功时再升级。 */ }
      }
      this.last = now;
      this.verifiedHead = result.head;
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
      } else if (result.state === "ready") {
        // 空闲检查发现没有经过编辑器的本地修改。
        this.batch ??= { first: now, last: now };
        this.count = result.count;
      } else if (recovery[result.state] === "retry") {
        if (previous) this.batch = { first: previous.first, last: this.batch?.last ?? previous.last };
        this.retryAt = now + (result.state === "busy" || result.state === "locked"
          ? Math.min(minute, 10_000 * 2 ** this.delays++) : minute);
      } else {
        this.cancel();
        this.halted = true;
        if (recovery[result.state] === "review") {
          this.blocked = { reason: result, key: started.key };
          this.deferReview();
          return;
        }
      }
    }
    if (auto) this.plan();
    this.update();
    if (auto && this.reconnected && networkFailure(result.state)) this.online();
  }

  get suspended() { return this.halted; }
}
