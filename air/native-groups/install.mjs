// [INPUT] 明确选定的 ego 配置、已安装的 Air 目录。
// [OUTPUT] 专用安装的本机工具、原生通信登记与权限。通用包保持原权限。
// [POS] 由 air/install.mjs 在写入前调用，所有文件沿用同一套备份和回滚。
// [PROTOCOL] 只允许一个已核对来源，不能改写其他扩展的登记。
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import {execFileSync} from "node:child_process";

const host = "org.volair.air.saved_groups";
const browser = "/Applications/ego lite.app/Contents/MacOS/ego lite";
const support = path.join(os.homedir(),"Library/Application Support");
export const executable = path.join(support,"Air/GroupCheck/air-check-groups");
// ego lite 0.6.5.39 在 macOS 实测从这里查找，即使使用独立的用户数据目录。
const registration = path.join(support,"Google/Chrome/NativeMessagingHosts",host+".json");

function compile(profile, id) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(),"air-group-build-"));
  try {
    const bin = path.join(tmp,"check");
    const prefix = process.arch==="arm64" ? "/opt/homebrew" : "/usr/local";
    const define = (key,value)=>"-D"+key+"="+JSON.stringify(value);
    execFileSync("/usr/bin/clang++", ["-std=c++20","-O2","-fobjc-arc","-Wall","-Wextra","-Werror",
      "-framework","Foundation","-I"+prefix+"/include",define("AIR_EXTENSION_ID",id),
      define("AIR_PROFILE_PATH",profile),define("AIR_BROWSER_PATH",fs.realpathSync(browser)),
      path.join(import.meta.dirname,"check.mm"),prefix+"/lib/libleveldb.a",prefix+"/lib/libsnappy.a",
      "-o",bin],{stdio:"inherit"});
    return fs.readFileSync(bin);
  } finally { fs.rmSync(tmp,{recursive:true,force:true}); }
}

export function prepareGroupCheck(changes, destination, installed, name, remove) {
  const prior = installed?.name==="Air" && installed.permissions?.includes("nativeMessaging");
  if (!prior && !name && !remove) return;
  if (process.platform!=="darwin" || installed?.name!=="Air") throw Error("仅支持 macOS 上已安装的 ego lite Air");
  const manifest = path.join(destination,"manifest.json");
  if (name) {
    if (!/^(Default|Profile [0-9]+)$/.test(name)) throw Error("请指定 ego 的配置目录名");
    const profile = fs.realpathSync(path.join(support,"Citro Labs/ego lite",name));
    const settings = JSON.parse(fs.readFileSync(path.join(profile,"Secure Preferences"),"utf8")).extensions?.settings;
    const entries = Object.entries(settings??{}).filter(([id,v])=>
      /^[a-p]{32}$/.test(id) && v.path===fs.realpathSync(destination));
    if (entries.length!==1) throw Error("当前配置未唯一匹配这个 Air 安装目录");
    const id = entries[0][0];
    const origin = "chrome-extension://"+id+"/";
    if (fs.existsSync(registration)) {
      const prev = JSON.parse(fs.readFileSync(registration,"utf8"));
      if (prev.name!==host || prev.path!==executable || prev.allowed_origins?.length!==1 ||
          prev.allowed_origins[0]!==origin) throw Error("本机登记与当前 Air 不符");
    } else if (fs.existsSync(executable) && !prior) throw Error("本机工具目录已被占用");
    if (remove) {
      if (!prior) throw Error("该 Air 没有启用本机核对");
      for (const file of [registration,executable]) if (fs.existsSync(file)) changes.set(file,null);
      return;
    }
    changes.set(executable,compile(profile,id));
    changes.set(registration,JSON.stringify({name:host,description:"Air 已保存分组只读核对",
      path:executable,type:"stdio",allowed_origins:[origin]},null,2)+"\n");
  }
  // 原地更新保留用户已开启的专用核对。普通安装不会申请该权限。
  const next = JSON.parse(changes.get(manifest));
  next.permissions.push("nativeMessaging");
  changes.set(manifest,JSON.stringify(next,null,2)+"\n");
}
