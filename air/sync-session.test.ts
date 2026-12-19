// [INPUT] 本机偏好替身与可控的引擎回执。
// [OUTPUT] 启停、计时、授权和迟到结果回归。
// [POS] 独立于真实笔记库的会话测试。
// [PROTOCOL] 不靠等待真实的一分钟验证计时。
import { expect, test } from "bun:test";
import { Session, permission } from "./src/obsidian/sync/session";
import type { Report } from "./src/obsidian/sync/engine";

const key = "a".repeat(64);
function setup() {
  let stored: unknown, calls = 0, updates = 0, closed = false;
  let result: Report = { state: "synced" };
  const local = { read: () => stored, write: (v: unknown) => { stored = v; } };
  const engine = {
    inspect: async (): Promise<Report> => ({ state: "ready", key }),
    run: async () => { calls++; return result; },
    close: () => { closed = true; },
  };
  const create = () => new Session(engine, local, () => { updates++; });
  return { local, create, engine, result: (v: Report) => { result = v; },
    counters: () => ({ calls, updates, closed }) };
}

test("本机授权和自动运行分离，重开保留暂停，撤销许可不再执行", async () => {
  const f = setup();
  const s = f.create();
  expect(permission({ key, mode: "enabled" })).toBeUndefined();
  expect(permission({ key: "", mode: "auto" })).toBeUndefined();
  await s.inspect();
  await s.run();
  s.set("auto");
  expect(f.counters().calls).toBe(0);
  s.set("manual");
  await s.run(true);
  expect(f.counters().calls).toBe(0);
  await s.run();
  expect(f.counters().calls).toBe(1);
  s.set("auto");
  await Promise.resolve();
  expect(f.counters().calls).toBe(2);
  s.edited();
  expect(s.next! - Date.now()).toBeWithin(59_000, 60_001);
  s.set("paused");
  expect(s.next).toBeUndefined();
  s.close();
  const again = f.create();
  await again.run(true);
  expect(f.counters().calls).toBe(2);
  expect(again.permit?.mode).toBe("paused");
  again.set("auto");
  await Promise.resolve();
  expect(f.counters().calls).toBe(3);
  again.set();
  await again.run();
  expect(f.counters().calls).toBe(3);
  expect(again.permit).toBeUndefined();
  again.close();
});

test("暂时读不到卷标识会重试，旧回执不能恢复已撤销或已更换的许可", async () => {
  const f = setup(), stable = "b".repeat(64);
  f.local.write({ key, mode: "auto" });
  const s = f.create();
  try {
    f.result({ state: "volume" });
    await s.run(true);
    expect(s.suspended).toBeFalse();
    expect(s.next! - Date.now()).toBeWithin(59000, 60001);
    f.result({ state: "synced", legacyKey: key, key: stable });
    const pending = s.run(true);
    f.local.write(null);
    await pending;
    expect(f.local.read()).toBeNull();
    f.local.write({ key, mode: "manual" });
    const second = s.run();
    const replacement = { key: "c".repeat(64), mode: "paused" };
    f.local.write(replacement);
    await second;
    expect(f.local.read()).toEqual(replacement);
  } finally { s.close(); }
});

test("自动失败退避，冲突后不因编辑重试，手动核对成功后恢复", async () => {
  const f = setup();
  f.local.write({ key, mode: "auto" });
  const s = f.create();
  try {
    for (const [state, seconds] of [["offline", 60], ["push", 120], ["unverified", 240]] as const) {
      f.result({ state });
      await s.run(true);
      s.edited();
      expect(s.next! - Date.now()).toBeWithin(seconds * 1000 - 1000, seconds * 1000 + 1);
    }
    f.result({ state: "conflict" });
    await s.run(true);
    s.edited();
    expect(s.suspended).toBeTrue();
    expect(s.next).toBeUndefined();
    await s.run(true);
    expect(f.counters().calls).toBe(4);
    f.result({ state: "synced" });
    await s.run();
    expect(s.suspended).toBeFalse();
    expect(s.last).toBeDefined();
    s.edited();
    expect(s.next).toBeDefined();
  } finally { s.close(); }
});

test("停用释放资源，未返回结果不能刷新状态、继续重试或重复启动", async () => {
  const f = setup();
  f.local.write({ key, mode: "auto" });
  let finish!: (value: Report) => void;
  f.engine.run = () => new Promise(resolve => { finish = resolve; });
  const s = f.create();
  const running = s.run(true);
  await s.run();
  s.close();
  const before = f.counters();
  finish({ state: "offline" });
  await running;
  expect(f.counters()).toEqual(before);
  expect(before.closed).toBeTrue();
  expect(s.report).toBeUndefined();
  expect(s.next).toBeUndefined();
});

test("冲突预览和确认使用本机许可，取消保留现场，合并回执驱动正常重试", async () => {
  const f = setup();
  const snapshot = { id:"test", files: [] };
  const calls: string[] = [];
  const engine = {
    ...f.engine,
    async inspectConflicts(target: string | undefined, check?: () => boolean) {
      expect(target).toBe(key);
      expect(check?.()).toBeTrue();
      calls.push("preview");
      return { state:"conflict" as const, snapshot };
    },
    async resolveConflicts(target: string | undefined, preview: typeof snapshot, choices: readonly unknown[], check?: () => boolean) {
      expect(target).toBe(key);
      expect(check?.()).toBeTrue();
      expect(preview).toBe(snapshot);
      expect(choices).toHaveLength(1);
      calls.push("resolve");
      return { state:"push" as const, committed:true };
    },
  };
  const session = new Session(engine, f.local, () => {});
  try {
    expect((await session.inspectConflicts()).state).toBe("approval");
    f.local.write({ key, mode:"auto" });
    expect((await session.inspectConflicts()).snapshot).toBe(snapshot);
    expect(calls).toEqual(["preview"]);
    const result = await session.resolveConflicts(snapshot, [{id:"a",kind:"local"}]);
    expect(result.committed).toBeTrue();
    expect(session.busy).toBeUndefined();
    expect(session.report?.state).toBe("push");
    expect(session.next).toBeDefined();
    expect(calls).toEqual(["preview","resolve"]);
  } finally { session.close(); }
});

function timed() {
  const f = setup(), calls: boolean[] = [];
  f.local.write({ key, mode: "auto" });
  let time = 0;
  const jobs = new Map<() => void, number>();
  const clock = {
    now: () => time,
    after(ms: number, cb: () => void) {
      jobs.set(cb, time + ms);
      return () => jobs.delete(cb);
    },
  };
  async function advance(ms: number) {
    const end = time + ms;
    for (;;) {
      const next = [...jobs].sort((a, b) => a[1] - b[1])[0];
      if (!next || next[1] > end) break;
      time = next[1];
      jobs.delete(next[0]);
      next[0]();
      await Promise.resolve();
    }
    time = end;
  }
  const s = new Session({
    ...f.engine,
    inspect: () => f.engine.inspect(),
    run: (_key, _check, idle) => { calls.push(!!idle); return f.engine.run(); },
  }, f.local, () => {}, clock);
  return { ...f, s, advance, calls };
}

test("编辑立即撤下上次成功，保存后合并计数，停笔满一分钟再同步，空闲每十分钟检查", async () => {
  const { s, engine, advance, calls } = timed();
  let reads = 0;
  engine.inspect = async () => { reads++; return { state: "ready", key, count: 2 }; };
  await s.run(true);
  expect(s.trigger).toBe("idle");
  s.edited();
  expect(s.report).toBeUndefined();
  expect(s.pendingText).toBe("待同步");
  await advance(59000);
  expect(reads).toBe(0);
  s.edited(true);
  s.edited(true);
  await advance(1500);
  expect(s.pendingText).toBe("2 项待同步");
  expect(reads).toBe(1);
  await advance(58499);
  expect(calls).toEqual([false]);
  await advance(1);
  expect(s.report?.state).toBe("synced");
  expect(s.pendingText).toBeUndefined();
  await advance(599999);
  expect(calls).toEqual([false, false]);
  await advance(600001);
  expect(calls).toEqual([false, false, true, true]);
  s.close();
  await advance(600000);
  expect(calls).toHaveLength(4);
});

test("连续编辑十五分钟触发安全尝试，未保存时等待，不会被空闲检查抢跑", async () => {
  const { s, advance, calls, result } = timed();
  result({ state: "editing" });
  for (let i = 0; i < 30; i++) {
    s.edited();
    expect(calls).toHaveLength(0);
    await advance(30000);
  }
  expect(calls).toEqual([false]);
  expect(s.report?.state).toBe("editing");
  result({ state: "synced" });
  s.edited(true);
  await advance(60000);
  expect(calls).toEqual([false, false]);
  expect(s.trigger).toBe("idle");
});

test("在途成功不清掉新输入，迟到的计数不覆盖后续编辑", async () => {
  const { s, engine, advance } = timed();
  let respond!: (value: Report) => void;
  engine.inspect = () => new Promise(resolve => { respond = resolve; });
  const running = s.run(true);
  s.edited(true);
  await running;
  expect(s.pendingText).toBe("待同步");
  await advance(1500);
  s.edited();
  respond({ state:"ready", count:9, key });
  await Promise.resolve();
  expect(s.pendingText).toBe("待同步");
  expect(s.next).toBe(61500);
  s.close();
});

test("仅在上次核对的同一提交且已保存并无改动时撤下空计时", async () => {
  const { s, engine, advance, result } = timed();
  result({ state:"synced", head:"old" });
  await s.run(true);
  for (const head of ["other", "old"]) {
    engine.inspect = async () => ({ state:"ready", count:0, key, head });
    s.edited(true);
    await advance(1500);
    expect(s.trigger).toBe(head === "old" ? "idle" : "edit");
  }
  expect(s.next).toBe(600000);
});

test("断线重连立即补试，重连不绕过暂停、冲突和已有暂存", async () => {
  const { s, result, calls, advance } = timed();
  result({ state:"offline" });
  await s.run(true);
  await advance(2000);
  result({ state:"synced" });
  s.online();
  await Promise.resolve();
  expect(calls).toHaveLength(2);
  expect(s.trigger).toBe("idle");
  for (const state of ["conflict","staged"] as const) {
    result({ state });
    await s.run();
    s.edited();
    s.online();
    expect(s.next).toBeUndefined();
    expect(s.report?.state).toBe(state);
  }
  s.set("paused");
  s.edited();
  s.online();
  await advance(1800000);
  expect(calls).toHaveLength(4);
});

test("手动模式不会继续显示旧成功，也不会自动提交", async () => {
  const { s, local, advance, calls } = timed();
  local.write({ key, mode:"manual" });
  await s.run();
  s.edited(true);
  expect(s.pendingText).toBe("待同步");
  await advance(1800000);
  expect(calls).toHaveLength(1);
});

test("在途网络失败收到重连只补试一次，不并行，之后仍然逐级退避", async () => {
  const { s, advance, result, calls } = timed();
  result({ state: "offline" });
  const running = s.run(true);
  s.online();
  s.online();
  expect(calls).toHaveLength(1);
  await running;
  expect(calls).toHaveLength(2);
  let now = 0;
  for (const minutes of [1, 2, 4, 8, 15, 15]) {
    const delay = 60000 * minutes;
    expect(s.next).toBe(now + delay);
    await advance(delay);
    now += delay;
  }
  expect(calls).toHaveLength(8);
});

test("空闲检查发现库外修改后只安排一次常规同步", async () => {
  const { s, advance, result, calls } = timed();
  await s.run(true);
  result({ state:"ready", count:3 });
  await advance(600000);
  expect(s.pendingText).toBe("3 项待同步");
  expect(s.trigger).toBe("edit");
  result({ state:"synced" });
  await advance(60000);
  expect(calls).toEqual([false,true,false]);
  expect(s.trigger).toBe("idle");
});

test("第三次网络失败才弹出，读取本地状态不增加次数，恢复后解除提醒", async () => {
  const { s, advance, result } = timed();
  result({ state:"offline" });
  await s.run(true);
  await s.inspect();
  expect(s.activity.issue).toBe("offline");
  expect(s.activity.warn).toBeUndefined();
  expect(s.activity.recent).toHaveLength(1);
  result({ state:"push" });
  await advance(60000);
  expect(s.activity.warn).toBeUndefined();
  result({ state:"unverified" });
  await advance(120000);
  expect(s.activity.warn).toBe("unverified");
  expect(s.activity.recent.map(r => r.state)).toEqual(["unverified", "push", "offline"]);
  result({ state:"synced" });
  s.online();
  await Promise.resolve();
  expect(s.activity.issue).toBeUndefined();
  await advance(1800000);
  expect(s.activity.overdue).toBeFalse();
  expect(s.activity.recent).toHaveLength(5);
  s.close();
});

test("只有未完成的编辑才触发半小时提醒，持续修改和重试都不重置计时", async () => {
  const { s, advance, result } = timed();
  result({state:"offline"});
  await s.run(true);
  await advance(1800000);
  expect(s.activity.overdue).toBeFalse();
  s.edited();
  await advance(1500000);
  s.edited();
  await advance(299999);
  expect(s.activity.overdue).toBeFalse();
  await advance(1);
  expect(s.activity.overdue).toBeTrue();
  result({state:"synced"});
  await s.run();
  expect(s.activity.overdue).toBeFalse();
  s.close();
});

test("冲突、已有暂存与授权问题立即提示，暂停、撤权或停用不会留下提醒", async () => {
  for (const state of ["conflict","staged","auth"] as const) {
    const { s, result, advance } = timed();
    s.edited();
    result({state, destination:"private", head:"abc", conflictNotes:2});
    await s.run(true);
    expect(s.activity.warn).toBe(state);
    expect(s.activity.recent).toEqual([{state, at:0}]);
    expect(s.suspended).toBeTrue();
    if (state === "conflict") s.set("paused");
    else if (state === "staged") { s.set(); expect(s.activity.recent).toHaveLength(0); }
    else s.close();
    await advance(1800000);
    expect(s.activity.overdue).toBeFalse();
    expect(s.activity.warn).toBeUndefined();
    s.close();
  }
});

test("页面恢复只补到期的一轮，旧计时回调、重复聚焦和手动暂停不触发重复同步", async () => {
  const f = setup(), callbacks: (() => void)[] = [];
  let now = 0;
  f.local.write({ key, mode: "auto" });
  const s = new Session(f.engine, f.local, () => {}, {
    now: () => now,
    after: (_ms, cb) => { callbacks.push(cb); return () => {}; },
  });
  await s.run(true);
  const old = callbacks[0];
  s.edited();
  now = 59000;
  await s.wake();
  expect(f.counters().calls).toBe(1);
  const saved = callbacks.at(-1)!;
  now += 3600000;
  await Promise.all([s.wake(), s.wake()]);
  old();
  saved();
  expect(f.counters().calls).toBe(2);
  expect(s.next).toBe(now + 600000);
  s.set("paused");
  now += 3600000;
  await s.wake();
  expect(f.counters().calls).toBe(2);
  expect(s.next).toBeUndefined();
  s.close();
});

test("联网不能提前提交正在编辑的下一批，停笔后只同步一次", async () => {
  const { s, calls, result, advance } = timed();
  result({ state: "offline" });
  await s.run(true);
  await advance(20000);
  s.edited();
  result({ state: "synced" });
  s.online();
  await advance(59999);
  expect(calls).toHaveLength(1);
  await advance(1);
  expect(calls).toHaveLength(2);
  expect(s.trigger).toBe("idle");
  s.close();
});

test("遇到保护时只读复查，撤权、暂停、替换许可或停用后迟到结果不能续传", async () => {
  for (const action of ["revoke", "pause", "replace", "close"]) {
    const { s, engine, local, calls, result, advance } = timed();
    let complete!: (report: Report) => void;
    engine.inspect = () => new Promise(resolve => { complete = resolve; });
    result({ state: "staged" });
    await s.run(true);
    await advance(10000);
    expect(s.busy).toBe("reading");
    if (action === "close") s.close();
    else if (action === "revoke") local.write(null);
    else local.write({ mode: action === "pause" ? "paused" : "auto", key: action === "replace" ? "d".repeat(64) : key });
    complete({ state: "ready", key, count: 0 });
    await Promise.resolve();
    s.online();
    await advance(3600000);
    expect(calls).toHaveLength(1);
    expect(s.next).toBeUndefined();
    expect(s.reviewAt).toBeUndefined();
    s.close();
  }
});

test("复查时遇上锁不会取消冲突保护，冲突标志消失但仍有正文改动时保留现场", async () => {
  const { s, engine, calls, result, advance } = timed();
  result({ state: "conflict" });
  await s.run(true);
  engine.inspect = async () => ({ state: "locked" });
  await advance(10000);
  expect(s.report?.state).toBe("conflict");
  engine.inspect = async () => ({ state: "ready", key, count: 1 });
  await advance(20000);
  expect(s.needsClean).toBeTrue();
  expect(calls).toHaveLength(1);
  expect(s.next).toBeUndefined();
  expect(s.reviewAt).toBeDefined();
  s.set("paused");
  await advance(3600000);
  expect(calls).toHaveLength(1);
  s.close();
});

test("本机许可暂时不能读取时只等待读回，长期无授权或暂停不能放行", async () => {
  for (const mode of ["auto", "paused", "manual", null]) {
    const { engine, counters } = setup();
    let time = 0, unreadable = true;
    const s = new Session(engine, {
      read() { if (unreadable) throw Error("storage"); return mode ? { key, mode } : null; },
      write() { throw Error("不能补写"); },
    }, () => {}, { now: () => time, after: () => () => {} });
    await s.run(true);
    expect(counters().calls).toBe(0);
    expect(s.report?.state).toBe("storage");
    time = 60000;
    await s.wake();
    expect(counters().calls).toBe(0);
    unreadable = false;
    time += 60000;
    await s.wake();
    expect(counters().calls).toBe(mode === "auto" ? 1 : 0);
    if (mode !== "auto") expect(s.next).toBeUndefined();
    s.close();
  }
});

test("保护复查只接受原许可，目标变更、认证异常、未知写入失败不循环重试", async () => {
  for (const state of ["approval", "auth", "failed", "stopped"] as const) {
    const { s, calls, result, advance } = timed();
    result({ state });
    await s.run(true);
    s.online();
    s.edited(true);
    await advance(3600000);
    expect(s.next).toBeUndefined();
    expect(s.reviewAt).toBeUndefined();
    expect(calls).toHaveLength(1);
    s.close();
  }
});

test("短锁逐级等候，不显示永久停机；恢复后清除提醒，下一次从短间隔开始", async () => {
  const { s, result, advance } = timed();
  let now = 0;
  result({ state: "locked" });
  await s.run(true);
  for (const delay of [10000, 20000, 40000, 60000, 60000]) {
    expect(s.next).toBe(now + delay);
    expect(s.activity.warn).toBe(now < 30000 ? undefined : "locked");
    await advance(delay);
    now += delay;
  }
  result({ state: "synced" });
  await advance(60000);
  expect(s.activity.issue).toBeUndefined();
  result({ state: "locked" });
  await s.run(true);
  expect(s.next).toBe(now + 70000);
  s.close();
});
