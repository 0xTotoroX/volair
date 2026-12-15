// [INPUT] 合成剪贴板、目标状态与编辑范围。
// [OUTPUT] 粘贴入口、公开权限与失效规则测试。
// [POS] 无真实图库、Cloudflare 或用户笔记依赖。
// [PROTOCOL] 不改本机状态。
import { expect, test } from "bun:test";
import { mode, pictures, tickets, touches } from "./src/obsidian/images/paste-rules";
import {objectKey} from "./src/obsidian/images/client";
const domain="images.example.com";
const key="2026/"+"c".repeat(32)+".png",url="https://"+domain+"/"+key;
test("新上传和已有回执兼容，拒绝错域、额外路径、查询参数",()=>{
  expect(objectKey(url,domain)).toBe(key);
  expect(objectKey("https://"+domain+"/PicGo/"+key,domain)).toBe("PicGo/"+key);
  for (const u of [url+"?sig=1",url+"#a",url.replace(domain,domain+".evil"),url.replace("2026","../2026"),url.replace("2026","other/2026")]) {
    expect(()=>objectKey(u,domain)).toThrow();
  }
});

test("仅在普通笔记的真实粘贴允许自动公开",()=>{
 for(const privacy of ["private","ignored","unknown"])expect(mode(privacy,true,"auto")).toBe("local");
 expect(mode("normal",false,"auto")).toBe("confirm");
 expect(mode("normal",true,"local")).toBe("local");
 expect(mode("normal",true,"auto")).toBe("auto");
 expect(mode("normal",true,undefined)).toBe("confirm");
});
test("剪贴板过滤和定位不改动文本",()=>{
 const fake=(type:string,html="")=>({files:[{type}],getData:(t:string)=>t==="text/html"?html:"text"}) as unknown as DataTransfer;
 expect(pictures(fake("text/html"))).toHaveLength(0);
 expect(pictures(fake("image/png"))).toHaveLength(1);
 expect(pictures(fake("image/jpeg","<p>text</p>"))).toHaveLength(0);
 expect(touches(4,4,4)).toBeFalse();
 expect(touches(4,3,4)).toBeTrue();
 expect(touches(4,4,7)).toBeTrue();
 expect(touches(4,0,2)).toBeFalse();
});
test("恢复入口拒绝无效任务",()=>{
 const id="a".repeat(64);
 expect(tickets([{token:"x",id,note:id,target:id},{id:"../foo"},null])).toHaveLength(1);
});
