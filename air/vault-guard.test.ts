import {test,expect} from "bun:test";
import {mkdtempSync,rmSync,writeFileSync,readdirSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {VaultGuard} from "./src/obsidian/vault-guard";
const live={active:true};
for (const kind of ["navigation","images"] as const) test(kind+" 未结束时同库排队，第二实例拒绝并发，退出后跳过排队任务",async()=>{
  const dir=mkdtempSync(join(tmpdir(),"air-lock-"));
  try{
    const g=new VaultGuard(()=>dir,dir),other=new VaultGuard(()=>dir,dir);
    const order:string[]=[], stopped={active:true};
    const first=g.run(kind,live,async()=>{
      order.push("begin");
      await expect(other.run("git",live,async()=>order.push("race"))).rejects.toThrow("正在处理");
      stopped.active=false;
      order.push("end");
    });
    const sync=g.run("git",live,async()=>order.push("git"));
    const later=g.run(kind,stopped,async()=>order.push("stale"));
    await Promise.all([first,sync,expect(later).rejects.toThrow("关闭")]);
    expect(order).toEqual(["begin","end","git"]);
    expect(g.state()).toBe("idle");
  }finally{rmSync(dir,{recursive:true})}
});
test("失败后重载仍受保护，必须人工核对，死进程不自动解锁",async()=>{
  const dir=mkdtempSync(join(tmpdir(),"air-lock-"));
  try{
    const g=new VaultGuard(()=>dir,dir);
    await expect(g.run("images",live,async()=>{throw Error("disk")})).rejects.toThrow("disk");
    const other=new VaultGuard(()=>dir,dir);
    await expect(other.run("git",live,async()=>1)).rejects.toThrow("核对");
    const file=join(dir,readdirSync(dir)[0].replace(".pending",""));
    other.acknowledge();
    writeFileSync(file,JSON.stringify({pid:9999999}));
    expect(other.state()).toBe("interrupted");other.acknowledge();
    expect(await other.run("git",live,async()=>42)).toBe(42);
  }finally{rmSync(dir,{recursive:true})}
});

test("旧 PID 被复用、损坏和遗落的恢复锁需显式核对，活进程不可强占", async () => {
  const {ownerRecord,ownerState}=await import("./src/obsidian/vault-guard");
  const dir=mkdtempSync(join(tmpdir(),"air-owner-"));
  const guard=new VaultGuard(()=>dir,dir);
  try {
    const file=await guard.run("git",live,async()=>join(dir,readdirSync(dir)[0]));
    const active=ownerRecord(),stale={...active,started:"earlier boot"};
    for(const content of [JSON.stringify(stale),"{", "null", '{"pid":0}', '{"pid":-1}']){
      writeFileSync(file,content);
      expect(ownerState(file)).toBe("interrupted");
      await expect(guard.run("git",live,async()=>1)).rejects.toThrow("核对");
      guard.acknowledge();expect(guard.state()).toBe("idle");
    }
    writeFileSync(file+".review",JSON.stringify(stale));
    expect(guard.state()).toBe("interrupted");
    guard.acknowledge();expect(guard.state()).toBe("idle");
    writeFileSync(file,JSON.stringify(active));
    expect(()=>guard.acknowledge()).toThrow("正在处理");
    expect(guard.state()).toBe("busy");
  }finally{rmSync(dir,{recursive:true,force:true})}
});
