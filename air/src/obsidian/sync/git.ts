// [INPUT] 已核实的工作目录和分开的 Git 参数。
// [OUTPUT] 有大小及时限的命令结果，区分短锁、资源暂不可用和未知写入失败。错误不含原文。
// [POS] 同步引擎的本机 Git 适配。
// [PROTOCOL] 无 shell，不沿用外部仓库环境，不弹出认证窗口。超时终止整组并等管道关闭。
import { spawn } from "node:child_process";
import { dirname } from "node:path";

export class GitError extends Error {
  constructor(readonly kind: "failed" | "transient" | "timeout" | "auth" | "limit" | "missing" | "locked" | "temporary") {
    super(kind);
  }
}

export function temporaryIO(error: unknown) {
  const code = (error as NodeJS.ErrnoException | undefined)?.code;
  return !!code && ["EAGAIN", "EBUSY", "EMFILE", "ENFILE", "EINTR", "ESTALE", "ETIMEDOUT"].includes(code);
}

export function failureKind(error: string): GitError["kind"] {
  if (/Authentication failed|Permission denied|could not read (Username|Password)|Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|No .*host key is known/i.test(error)) return "auth";
  if (/^(?:fatal|error): (?:.*cannot lock ref .*: )?Unable to create '[^\r\n]+\.lock': File exists\.?\r?$/im.test(error)) return "locked";
  if (/^(?:ssh: |kex_exchange_identification: |banner exchange: )?(?:Connection (?:closed by|reset by|timed out)|connect to host .*: (?:Connection timed out|Connection refused)|Could not resolve hostname)|^client_loop: send disconnect: Broken pipe|^mux_client_request_session: read from master failed/im.test(error)) return "transient";
  return "failed";
}

export function git(root: string, args: string[], index?: string, input?: string, folder?: string): Promise<string> {
  const env = { ...process.env };
  for (const key of Object.keys(env)) {
    if (key.startsWith("GIT_") || key.startsWith("SSH_ASKPASS")) delete env[key];
  }
  Object.assign(env, {
    LC_ALL: "C", GIT_OPTIONAL_LOCKS: "0", GIT_TERMINAL_PROMPT: "0",
    GIT_ASKPASS: "/usr/bin/false", SSH_ASKPASS_REQUIRE: "never",
    GIT_SSH_COMMAND: "/usr/bin/ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15",
    GCM_INTERACTIVE: "never", GIT_EDITOR: "/usr/bin/false", GIT_MERGE_AUTOEDIT: "no",
    GIT_CEILING_DIRECTORIES: dirname(root), GIT_ALLOW_PROTOCOL: "ssh:https:file", GIT_NO_LAZY_FETCH: "1",
  });
  if (folder && /^\/tmp\/air-git-[A-Za-z0-9]{6}$/.test(folder)) {
    env.GIT_SSH_COMMAND += " -o ControlMaster=auto -o ControlPersist=30s -o ControlPath=" + folder + "/%C";
  }
  if (index) env.GIT_INDEX_FILE = index;

  return new Promise((resolve, reject) => {
    const child = spawn("/usr/bin/git", [
      "-c", "credential.interactive=false", "-c", "core.fsmonitor=false",
      "-c", "submodule.recurse=false", "-c", "rerere.enabled=false",
      "-c", "maintenance.auto=false", "-c", "gc.auto=0", ...args,
    ], { cwd: root, env, stdio: [input === undefined ? "ignore" : "pipe", "pipe", "pipe"], detached: true });
    if (input !== undefined) {
      child.stdin?.on("error", () => {}); // Git 提前关闭输入时使用其退出码。
      child.stdin?.end(input);
    }
    const data: Buffer[] = [];
    let length = 0, error = "", failure: GitError | undefined;
    function stop(kind: "limit" | "timeout") {
      if (failure) return;
      failure = new GitError(kind);
      if (child.pid) {
        try { process.kill(-child.pid, "SIGKILL"); }
        catch { child.kill("SIGKILL"); }
      }
    }
    const timeout = setTimeout(() => stop("timeout"), 60_000);
    child.stdout!.on("data", (chunk: Buffer) => {
      length += chunk.length;
      if (length > 16 * 1024 * 1024) stop("limit");
      else data.push(chunk);
    });
    child.stderr!.on("data", chunk => {
      if (error.length < 8192) error += chunk.toString();
    });
    child.on("error", error => { failure ??= new GitError(temporaryIO(error) ? "temporary" : "missing"); });
    child.on("close", code => {
      clearTimeout(timeout);
      // 读超时可以整轮重查。写入结果未知时不自动重放提交、合并或钩子。
      if (failure?.kind === "timeout" && ["rev-parse", "status", "ls-files", "ls-tree", "diff",
        "symbolic-ref", "merge-base", "cat-file", "log"].includes(args[0])) return reject(new GitError("temporary"));
      if (failure) return reject(failure);
      if (code !== 0) {
        return reject(new GitError(failureKind(error)));
      }
      resolve(Buffer.concat(data).toString("utf8"));
    });
  });
}
