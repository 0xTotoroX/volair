// [INPUT] 当前会话的编辑时间与实际同步回执，不接受文件内容。
// [OUTPUT] 提醒等级、超时标志和最近五次同步结果。
// [POS] 由 Session 持有，轻量刷新和状态页重绘不计为一次同步。
// [PROTOCOL] 只记状态和时间。暂停、撤权或停用时取消超时，未核对远端不能当作成功。
import type { Report } from "./engine";
import type { State } from "./repository";
import type { Clock } from "./session";
import { recovery } from "./recovery";

export function networkFailure(state: State) {
  return recovery[state] === "network";
}

function delayed(state: State) {
  return networkFailure(state) || recovery[state] === "retry" || state === "other";
}

export class Activity {
  readonly recent: { at: number; state: State }[] = [];
  issue?: State;
  overdue = false;
  private failures = 0;
  private timer?: () => void;

  constructor(private clock: Clock, private update: () => void) {}

  get warn() {
    return this.issue && (!delayed(this.issue) || this.failures >= 3) ? this.issue : undefined;
  }

  pending(since = this.clock.now()) {
    if (this.timer || this.overdue) return;
    this.timer = this.clock.after(Math.max(0, since + 30 * 60_000 - this.clock.now()), () => {
      this.timer = undefined;
      this.overdue = true;
      this.update();
    });
  }

  clearIssue() {
    this.issue = undefined;
    this.failures = 0;
  }

  reset() {
    this.timer?.();
    this.timer = undefined;
    this.overdue = false;
    this.clearIssue();
  }

  // 只读复查不挤占最近五次同步记录，也不重置编辑的等待时间。
  waiting(state: State) {
    if (this.issue !== state) this.clearIssue();
    this.issue = state;
    this.failures++;
  }

  record(result: Report, auto: boolean) {
    const { state } = result;
    if (state === "ready") {
      this.clearIssue();
      if (auto && result.count) this.pending();
      return;
    }
    this.recent.unshift({ at: this.clock.now(), state });
    this.recent.length = Math.min(5, this.recent.length);
    if (state === "synced" || state === "stopped" || !auto) {
      this.reset();
      return;
    }
    if (networkFailure(state)) {
      if (this.issue && !networkFailure(this.issue)) this.clearIssue();
      this.failures++;
      this.issue = state;
      if (state === "push" || result.pending) this.pending();
    } else if (state === "changed" || state === "editing") {
      this.clearIssue();
    } else {
      this.waiting(state);
      if (state === "conflict" || state === "staged") this.pending();
    }
  }
}
