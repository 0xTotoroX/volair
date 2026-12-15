// [INPUT] 已核对的仓库、单轮网络操作和每次重试前的许可检查。
// [OUTPUT] 一轮内复用的 SSH 通道，短暂断线的只读重试。
// [POS] 仅同步引擎的联网阶段使用。短路径适配 macOS Unix socket 长度限制。
// [PROTOCOL] 不改 SSH 配置，不复用外部套接字，不自动重放推送。认证和主机指纹错误直接上报。
import { execFile } from "node:child_process";
import { lstatSync, mkdtempSync, readdirSync, rmdirSync } from "node:fs";
import { join } from "node:path";
import { promisify } from "node:util";
import { git, GitError } from "./git";

export async function retryRead<T>(read: () => Promise<T>, validate: () => Promise<void>,
  wait = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms))): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try { return await read(); }
    catch (error) {
      if (!(error instanceof GitError) || error.kind !== "transient" || attempt >= 2) throw error;
      await wait(attempt === 0 ? 500 : 1500);
      await validate();
    }
  }
}

export class RemoteTransport {
  private folder?: string;
  constructor(private root: string, private ssh: boolean) {}

  run(args: string[]) {
    if (this.ssh && !this.folder) {
      try { this.folder = mkdtempSync("/tmp/air-git-"); }
      catch { this.ssh = false; } // 无私有临时目录时仍走原先的独立连接。
    }
    return git(this.root, args, undefined, undefined, this.folder);
  }

  async close() {
    const dir = this.folder;
    this.folder = undefined;
    if (!dir) return;
    try {
      for (const name of readdirSync(dir)) {
        const socket = join(dir, name);
        if (!/^[a-f0-9]{40,64}$/.test(name) || !lstatSync(socket).isSocket()) continue;
        // -O exit 只向本轮的控制套接字发结束命令，不建立新连接。
        await promisify(execFile)("/usr/bin/ssh", ["-F","/dev/null","-S",socket,"-O","exit","localhost"], { timeout: 2000 });
      }
    } catch { /* 进程已退出或套接字消失。ControlPersist 同时限制空闲寿命。 */ }
    try { rmdirSync(dir); } catch { /* 不递归清理未知文件。 */ }
  }
}
