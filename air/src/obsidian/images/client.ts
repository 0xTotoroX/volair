// [INPUT] 指定操作、公开目标指纹及图片字节。
// [OUTPUT] 已核对版本和返回结构的子进程结果。
// [POS] 仅启动本人在本机确认的 Volair，敏感参数只经管道。
// [PROTOCOL] 不读取库设置中的执行路径，不把命令输出或 URL 记入日志。
import { execFile, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { readFile, realpath, stat } from "node:fs/promises";
import { promisify } from "node:util";
// 旧授权及本地临时签名只接受原摘要。仅经本机确认并通过 Apple 签名验证后记录团队。
export type Trust = { bundle:string; hash:string; team?:string };
export const localKey = "air-library:image-host";
const identifier = 'identifier "app.vorsmate.mac"';
const codesign = promisify(execFile);

export function signingRequirement(team?:string) {
  if (team === undefined) return identifier;
  if (typeof team !== "string" || !/^[A-Z0-9]{10}$/.test(team)) throw new Error("Invalid signing team");
  // Apple Development 和 Developer ID Application，明确排除其他用途的证书。
  return identifier + ' and anchor apple generic and certificate leaf[subject.OU] = "' + team +
    '" and (certificate leaf[field.1.2.840.113635.100.6.1.2] exists or certificate leaf[field.1.2.840.113635.100.6.1.13] exists)';
}

export async function verify(bundle:string, root:string, signal:AbortSignal, prior?:Trust):Promise<Trust> {
  const failure = new ImageError("请在 Air 的图片设置中重新确认本机 Volair.app。");
  try {
    if (typeof bundle !== "string" || /[\x00-\x1f\x7f]/.test(bundle) || !bundle.startsWith("/") || !/(?:^|\/)(?:Volair|Vorsmate)\.app$/.test(bundle) || await realpath(bundle) !== bundle) throw failure;
    if (prior && (prior.bundle !== bundle || !/^[0-9a-f]{64}$/.test(prior.hash))) throw failure;
    const vault = (await realpath(root)).normalize("NFC").toLowerCase();
    const path = bundle.normalize("NFC").toLowerCase();
    if (path === vault || path.startsWith(vault + "/") || vault === "/") throw failure;
    const exe = bundle + "/Contents/MacOS/Vorsmate";
    if (await realpath(exe) !== exe) throw failure;
    const before = await stat(exe, {bigint:true});
    const options = { signal, timeout:8000 };
    let team = prior?.team;
    if (!prior) {
      const { stderr } = await codesign("/usr/bin/codesign",["-dv",bundle],options);
      team = /^TeamIdentifier=([A-Z0-9]{10})$/m.exec(stderr)?.[1];
    }
    await codesign("/usr/bin/codesign",["--verify","--deep","--strict","-R="+signingRequirement(team),bundle],options);
    const hash = digest(await readFile(exe,{signal}));
    if (prior && !team && prior.hash !== hash) throw failure;
    const after = await stat(exe, {bigint:true});
    if (before.ino !== after.ino || before.dev !== after.dev || before.ctimeNs !== after.ctimeNs ||
        await realpath(exe) !== exe || signal.aborted) throw failure;
    return team ? {bundle, hash, team} : {bundle, hash};
  } catch { throw failure; }
}
export const maxBytes = 12 * 1024 * 1024;
export type Target = { domain:string; target:string; paste?:"auto"|"confirm"|"local"; paused?:boolean };
export type Picture = { bytes:Buffer; ext:string };
export type Client = {
  status():Promise<Target>;
  validateSVG(bytes:Buffer):Promise<void>;
  fetch(source:string):Promise<Picture>;
  upload(bytes:Buffer, to:Target, permitted:()=>boolean):Promise<string>;
};
export function digest(bytes:Buffer) { return createHash("sha256").update(bytes).digest("hex"); }
export function objectKey(url:string,domain:string) {
  const base = "https://" + domain + "/";
  const key = url.slice(base.length);
  if (!url.startsWith(base) || !/^(?:PicGo\/)?\d{4}\/[a-f0-9]{32}\.(png|jpg|gif|webp|svg)$/.test(key)) {
    throw new ImageError(messages.conflict);
  }
  return key;
}
export class ImageError extends Error {}
const messages: Record<string,string> = {
  configuration:"请先在本机配置 Volair 图床，或重新核对公开目标。",
  credentials:"请核对本机钥匙串中的图床凭据。",
  svg:"仅支持 2 MiB 内的静态 SVG。请检查尺寸、脚本、外部引用和样式。",
  format:"图片格式、尺寸或大小不受支持。",
  network:"来源地址、网络或服务响应未通过检查。",
  storage:"无法保存原图或历史记录。",
  conflict:"目标内容与原图不一致，已停止改写。",
  busy:"图床正忙，请稍后重试。", paused:"已暂停，请在 Volair 中恢复。",
  protocol:"请核对 Volair 与 Air 的版本。",
};

export async function request(trust:Trust, root:string, signal:AbortSignal, action:string, value:object, permitted?:()=>boolean):Promise<any> {
  if (!trust || !/^[0-9a-f]{64}$/.test(trust.hash)) throw new ImageError("请先在图片设置中确认本机 Volair.app。");
  await verify(trust.bundle,root,signal,trust);
  const binary = trust.bundle + "/Contents/MacOS/Vorsmate";
  return new Promise((resolve,reject) => {
    if (signal.aborted || (permitted && !permitted())) return reject(new ImageError("已取消。"));
    const child = spawn(binary, ["image-host"], {stdio:["pipe","pipe","ignore"], shell:false});
    const chunks:Buffer[] = [];
    let length = 0, stopped = false;
    const stop = () => { stopped = true; child.kill("SIGKILL"); };
    const timeout = setTimeout(stop, ["upload","publish","archive"].includes(action) ? 110000 : action === "fetch" ? 30000 : 5000);
    signal.addEventListener("abort",stop,{once:true});
    child.stdin.on("error", () => stop());
    child.stdout.on("error", () => stop());
    child.stdout.on("data",(chunk:Buffer) => {
      length += chunk.length;
      if (length > maxBytes * 4/3 + 2048) stop();
      else chunks.push(chunk);
    });
    child.on("error", () => reject(new ImageError("无法启动 Volair，请检查安装位置。")));
    child.once("close",code => {
      clearTimeout(timeout);
      signal.removeEventListener("abort",stop);
      try {
        if (stopped || signal.aborted) throw Error();
        const result = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        if (result.version !== 1 || result.action !== action) throw Error();
        if (code !== 0 || result.ok !== true) {
          reject(new ImageError(Object.hasOwn(messages,result.error) ? messages[result.error] : messages.protocol));
        } else resolve(result);
      } catch { reject(new ImageError("图床没有及时返回有效结果。")); }
    });
    child.stdin.end(JSON.stringify({version:1,action,...value}));
  });
}

export async function connect(trust:Trust,root:string,signal:AbortSignal):Promise<Client> {
  const call = (action:string,value:object) => request(trust,root,signal,action,value);
  const info = await call("capabilities",{});
  if (!["status","fetch","upload","stage","publish","inspect"].every(a => info.actions?.includes(a))) throw new ImageError(messages.protocol);
  return {
    async validateSVG(bytes) {
      if (!info.actions.includes("validate-svg")) throw new ImageError(messages.protocol);
      if (!bytes.length || bytes.length > 2*1024*1024) throw new ImageError(messages.svg);
      await call("validate-svg",{data:bytes.toString("base64")});
    },
    async status() {
      const {domain,target,paste,paused} = await call("status",{});
      if (!/^[a-z0-9.-]+\.[a-z]{2,}$/.test(domain) || !/^[0-9a-f]{64}$/.test(target)) throw new ImageError(messages.configuration);
      return {domain,target,paste,paused};
    },
    async fetch(source) {
      const {data,ext} = await call("fetch",{source});
      const bytes = Buffer.from(data,"base64");
      if (!bytes.length || bytes.length > maxBytes || !/^(png|jpg|gif|webp|svg)$/.test(ext)) throw new ImageError(messages.format);
      return {bytes,ext};
    },
    async upload(bytes,to,permitted) {
      const {id} = await request(trust,root,signal,"stage",{target:to.target,data:bytes.toString("base64")},permitted);
      const {url}=await request(trust,root,signal,"publish",{target:to.target,id},permitted);
      objectKey(url,to.domain);
      return url;
    },
  };
}
