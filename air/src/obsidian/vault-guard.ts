// [INPUT] 桌面库真实路径、功能生命周期与写入任务。
// [OUTPUT] 同库互斥执行、暂时无法核实持有者时拒绝写入、未完成写入标记与显式恢复。
// [POS] 导航、图片和 Git 共用。宿主重载也不能越过前一操作。
// [PROTOCOL] 文件变更完整落盘后才能返回。中途失败抛错，禁止定时清理标记。
import { createHash, randomUUID } from "node:crypto";
import { mkdirSync, readFileSync, realpathSync, unlinkSync, writeFileSync, linkSync, existsSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

type Kind = "navigation" | "images" | "git";
type Lifetime = { readonly active: boolean };
export type GuardState = "idle" | "busy" | "interrupted";
// PID 会跨重启或进程退出复用。使用桌面系统记录的启动时间，时区与区域固定。
// 只在本进程首次写入及发现其他持有者时调用，不在目录刷新或轮询里启动 ps。
function startOf(pid: number): string | undefined {
  const result = spawnSync("/bin/ps", ["-p", String(pid), "-o", "lstart="], {
    encoding: "utf8", env: { LC_ALL: "C", TZ: "UTC" }, timeout: 1500,
  });
  return result.status === 0 ? result.stdout.trim() || undefined : undefined;
}

let started: string | undefined;
export function ownerRecord() {
  started ??= startOf(process.pid);
  if (!started) throw new VaultBusy("busy", "暂时无法核实本机进程，已停止写入。");
  return { pid: process.pid, started };
}

export function ownerState(file: string): GuardState {
  let raw: string;
  try { raw = readFileSync(file, "utf8"); }
  catch (error: any) { return error.code === "ENOENT" ? "idle" : "busy"; }
  let owner;
  try { owner = JSON.parse(raw); } catch { return "interrupted"; }
  // 旧的恢复标记只有进程号。损坏或无效的 PID 不能用于进程组探测。
  const pid = typeof owner === "number" ? owner : owner?.pid;
  if (!Number.isSafeInteger(pid) || pid < 1 || pid > 2147483647) return "interrupted";
  try { process.kill(pid, 0); }
  catch (e: any) {
    if (e.code === "ESRCH") return "interrupted";
    if (e.code !== "EPERM") return "busy";
  }
  if (typeof owner.started !== "string") return "busy";
  const actual = pid === process.pid ? ownerRecord().started : startOf(pid);
  return actual && actual !== owner.started ? "interrupted" : "busy";
}

function claim(file: string, value: string) {
  const temp = file + "." + randomUUID();
  writeFileSync(temp, value, { mode: 0o600, flag: "wx", flush: true });
  try { linkSync(temp, file); }
  finally { unlinkSync(temp); }
}

export class VaultBusy extends Error {
  constructor(public state: GuardState, message?: string) {
    super(message ?? (state === "interrupted" ? "上次写入未完成，请先核对文件并解除保护。" : "笔记库正在处理其他操作，请稍后重试。"));
  }
}

export class VaultGuard {
  private queue = Promise.resolve();
  private key?: string;
  constructor(private basePath: () => string, private store = join(homedir(), "Library/Application Support/Volair/vault-locks")) {}

  private file(): string {
    if (!this.key) {
      const path = realpathSync.native(this.basePath());
      const key = createHash("sha256").update(path.normalize("NFC")).digest("hex");
      mkdirSync(this.store, { recursive: true, mode: 0o700 });
      this.key = join(this.store, key);
    }
    return this.key;
  }

  state(): GuardState {
    const file = this.file();
    const review = ownerState(file + ".review");
    if (review !== "idle") return review;
    if (existsSync(file + ".pending")) return "interrupted";
    return ownerState(file);
  }

  // 只有核对后的显式操作能恢复中断。活进程与无法判断的持有者都保留。
  acknowledge(): void {
    const f = this.file(), recovery = f + ".review";
    const status = ownerState(recovery);
    if (status === "busy") throw new VaultBusy("busy");
    if (status === "interrupted") unlinkSync(recovery);
    claim(recovery, JSON.stringify(ownerRecord()));
    try {
      const owner = ownerState(f);
      if (owner === "busy") throw new VaultBusy("busy");
      if (owner === "interrupted") unlinkSync(f);
      if (existsSync(f + ".pending")) unlinkSync(f + ".pending");
    } finally { unlinkSync(recovery); }
  }

  run<T>(kind: Kind, scope: Lifetime, work: () => Promise<T>): Promise<T> {
    const run = this.queue.then(async () => {
      if (!scope.active) throw new Error("功能已关闭");
      const f = this.file();
      const value = JSON.stringify({...ownerRecord(), kind, time:Date.now()});
      try { claim(f, value); }
      catch (e: any) { if (e.code === "EEXIST") throw new VaultBusy(this.state()); throw e; }
      let release = true;
      try {
        if (existsSync(f + ".review")) throw new VaultBusy(this.state());
        if (existsSync(f + ".pending")) throw new VaultBusy("interrupted");
        try { return await work(); }
        catch (e) {
          if (kind !== "git") {
            release = false;
            writeFileSync(f + ".pending", value, {mode:0o600, flag:"wx", flush:true});
            release = true;
          }
          throw e;
        }
      } finally { if (release) unlinkSync(f); }
    });
    this.queue = run.then(() => {}, () => {});
    return run;
  }
}
