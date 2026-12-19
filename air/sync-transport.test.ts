// [INPUT] 模拟的 Git 连接错误与授权检查。
// [OUTPUT] 暂时断线可重试，认证、拒推和撤权不得继续。
// [POS] 不使用真实远端或凭据。
// [PROTOCOL] 只允许在授权仍有效时重试读取。
import { test, expect } from "bun:test";
import { failureKind, GitError } from "./src/obsidian/sync/git";
import { retryRead } from "./src/obsidian/sync/transport";

test("握手断线最多补读两次，每次重查授权，恢复立即结束", async () => {
  for (const until of [1,2,3,4]) {
    const calls:string[] = [];
    let count = 0;
    const run = retryRead(async () => {
      calls.push("read");
      if (++count < until) throw new GitError(failureKind("Connection closed by 127.0.0.1 port 443"));
      return "ok";
    }, async () => { calls.push("permit"); }, async () => {});
    if (until === 4) await expect(run).rejects.toThrow("transient");
    else expect(await run).toBe("ok");
    expect(calls).toEqual(["read","permit","read","permit","read"].slice(0,2*Math.min(3,until)-1));
  }
});

test("认证、主机指纹和服务端拒绝不短重试，延时内撤权立即停止", async () => {
  for (const [line, kind] of [["Permission denied (publickey).","auth"],["Host key verification failed.","auth"],
    ["REMOTE HOST IDENTIFICATION HAS CHANGED!","auth"],["remote: Connection closed by peer","failed"],
    ["[rejected] main -> main (non-fast-forward)","failed"]]) {
    let n = 0;
    expect(failureKind(line)).toBe(kind);
    await expect(retryRead(async () => { n++; throw new GitError(failureKind(line)); }, async () => {})).rejects.toThrow(kind);
    expect(n).toBe(1);
  }
  let n = 0;
  await expect(retryRead(async () => { n++; throw new GitError("transient"); },
    async () => { throw new Error("revoked"); }, async () => {})).rejects.toThrow("revoked");
  expect(n).toBe(1);
});

test("本机 Git 明确的并发锁与权限拒绝、日志中的普通文件名分开", () => {
  for (const line of [
    "fatal: Unable to create '/tmp/repo/.git/index.lock': File exists.",
    "error: cannot lock ref 'refs/heads/main': Unable to create '/tmp/repo/.git/refs/heads/main.lock': File exists.",
  ]) expect(failureKind(line)).toBe("locked");
  expect(failureKind("fatal: Unable to create '/tmp/repo/.git/index.lock': Permission denied")).toBe("auth");
  expect(failureKind("remote: error: Unable to create 'refs/heads/main.lock': File exists.")).toBe("failed");
  expect(failureKind("local file index.lock changed")).toBe("failed");
});
