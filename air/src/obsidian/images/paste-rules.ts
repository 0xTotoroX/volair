// [INPUT] 剪贴板文件、公开方式、本库隐私和编辑器的变更范围。
// [OUTPUT] 只处理纯图片粘贴，校验临时锚点及恢复记录。
// [POS] 无宿主依赖的粘贴规则。
// [PROTOCOL] 不推断混合文本意图。未核实目标不得自动上传。
export function pictures(data:DataTransfer|null) {
  if (!data || !data.files.length) return [];
  const files=Array.from(data.files);
  if (files.some(f=>!f.type.startsWith("image/"))) return [];
  const html=data.getData("text/html");
  if (html && (/<(?:video|audio|table)\b/i.test(html) || data.getData("text/plain").trim())) return [];
  return files;
}

export function touches(pos:number,from:number,to:number) {
  return from<to && from<=pos && pos<=to;
}
export function mode(privacy:string,trusted:boolean,policy?:string) {
  if(privacy!=="normal" || policy==="local") return "local";
  return trusted && policy==="auto" ? "auto" : "confirm";
}
export type Ticket={token:string;note:string;id:string;target:string};
export const ticketsKey="air-library:paste-tickets-v1";
export function tickets(value:unknown):Ticket[] {
  return Array.isArray(value) ? value.filter(t=>t && typeof t.token==="string" &&
    [t.note,t.id,t.target].every(s=>typeof s==="string" && /^[a-f0-9]{64}$/.test(s))) : [];
}
