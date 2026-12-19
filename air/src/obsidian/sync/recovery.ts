// [INPUT] 经过分类的同步结果。
// [OUTPUT] 一次执行结束后允许的下一步。
// [POS] 调度、状态栏和提醒共用，不执行 Git。
// [PROTOCOL] 新状态须明确选择恢复方式。只读复查不能改许可、解锁、暂存或处理冲突。
import type { State } from "./repository";

type Action = "normal" | "retry" | "network" | "review" | "stop";

export const recovery = {
  ready: "normal", synced: "normal",
  busy: "retry", locked: "retry", changed: "retry", editing: "retry", volume: "retry", temporary: "retry", storage: "retry",
  offline: "network", push: "network", unverified: "network",
  other: "review", legacy: "review", repository: "review", staged: "review",
  abnormal: "review", conflict: "review", interrupted: "review",
  approval: "stop", auth: "stop", stopped: "stop", failed: "stop",
} as const satisfies Record<State, Action>;
