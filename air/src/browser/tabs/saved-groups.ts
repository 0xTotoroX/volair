// [INPUT] 每个待新建组的候选名、主机名和旧组名摘要。
// [OUTPUT] 按项返回保存列表是否命中。不能核实则整批暂停。
// [POS] 仅专用安装声明原生通信权限，普通扩展不调用本机工具。
// [PROTOCOL] 不向本机工具转发网页请求、明文标题或网址。配置标识只保存在本机。
const host = "org.volair.air.saved_groups";
const profileKey = "air.savedCheck.profile";
export const healthKey = "air.savedCheck.health";
export const retryAlarm = "air.savedCheck.retry";

export function verifierEnabled() {
  return chrome.runtime.getManifest().permissions?.includes("nativeMessaging") === true;
}

async function query(checks:string[][]) {
  const state = await chrome.storage.local.get([profileKey,healthKey]);
  const profile = state[profileKey] ?? crypto.randomUUID();
  if (!state[profileKey]) await chrome.storage.local.set({[profileKey]:profile});
  const matches:boolean[] = [];
  // 每次调用有大小上限。即使没有待建组，安装后也要核对配置是否配对。
  let ok = true;
  for (let i=0;i<Math.max(checks.length,1);i+=128) {
    const batch = checks.slice(i,i+128);
    const answer = await chrome.runtime.sendNativeMessage(host,{v:1,profile,checks:batch}).catch(()=>null);
    if (answer?.v!==1 || answer.unavailable || !Array.isArray(answer.matches) ||
        answer.matches.length!==batch.length || !answer.matches.every((v:unknown)=>typeof v==="boolean")) {
      ok = false;
      break;
    }
    matches.push(...answer.matches);
  }
  const health = ok ? "ready" : "unavailable";
  if (state[healthKey]!==health) await chrome.storage.local.set({[healthKey]:health});
  return ok ? matches : null;
}

// 有防重记录的站点必须连续两次核对为空，避免刚关闭时浏览器仍在落盘。
export async function savedGroups(checks:string[][], previous:boolean[]) {
  const first = await query(checks);
  if (!first || !first.some((found,i)=>!found && previous[i])) return first;
  await new Promise(resolve=>setTimeout(resolve,1500));
  const second = await query(checks);
  return second && second.map((found,i)=>found || first[i]);
}
