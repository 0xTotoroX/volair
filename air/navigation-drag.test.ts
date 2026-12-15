// [INPUT] 最小指针事件与窗口接收器。
// [OUTPUT] 边界、拖动阈值、交接去重与跨应用开关检查。
// [POS] 不接触系统鼠标或真实剪贴板。
// [PROTOCOL] 交接只能发生一次，取消不得留下预览与事件。
import { expect, test } from "bun:test";
import { beyond, exporter, provideDrag, trackPointer } from "./src/obsidian/navigation/drag";

const bounds={left:40,right:260,top:90,bottom:500} as DOMRect;
test("列表上下保留边缘滚动，越过侧边或整个窗口时向外拖",()=>{
  const win={innerWidth:900,innerHeight:680};
  expect(beyond(bounds,50,30,win)).toBe(false);
  expect(beyond(bounds,50,550,win)).toBe(false);
  expect(beyond(bounds,261,101,win)).toBe(true);
  expect(beyond(bounds,39,101,win)).toBe(true);
  expect(beyond(bounds,120,680,win)).toBe(true);
});
test("跨应用功能按宿主启停，旧作用域卸载不影响新作用域",()=>{
  const callbacks:Array<()=>void>=[];
  const scope={app:{},register:(fn:()=>void)=>callbacks.push(fn)} as any;
  const latest=()=>{};
  provideDrag(scope,()=>{});provideDrag(scope,latest);
  callbacks[0]();
  expect(exporter(scope.app)).toBe(latest);
  expect(exporter({} as any)).toBeUndefined();
  callbacks[1]();
  expect(exporter(scope.app)).toBeUndefined();
});
test("快速越界不会启动第二次拖动，释放所有监听、捕获和预览",()=>{
  const handlers=new Map<string,Function>();
  const calls:string[]=[];
  const win={innerWidth:900,innerHeight:700,
    addEventListener:(type:string,f:Function)=>handlers.set(type,f),
    removeEventListener:(type:string)=>handlers.delete(type),cancelAnimationFrame(){}};
  const doc={defaultView:win,createElement:()=>({setAttribute(){},style:{},append(){},remove(){calls.push("removed");}}),body:{append(){}}};
  let captured=false;
  const node={...win,draggable:true,ownerDocument:doc,isConnected:true,querySelector:()=>null,
    hasPointerCapture:()=>captured,setPointerCapture:()=>{captured=true;},releasePointerCapture:()=>{captured=false;},
    getBoundingClientRect:()=>bounds};
  const ev={pointerId:4,clientX:70,clientY:110,buttons:1,isTrusted:true,preventDefault(){}};
  const stop=trackPointer(ev as any,node as any,node as any,{
    start(){calls.push("start");return true;},hover(){},drop(){calls.push("drop");},
    outside(){calls.push("native");},end(){calls.push("end");}
  });
  const move=(x:number)=>handlers.get("pointermove")?.({...ev,clientX:x});
  move(72);expect(calls).toEqual([]);
  move(441);move(490);stop();
  expect(calls).toEqual(["start","removed","native","end"]);
  expect(node.draggable).toBe(false);
  expect(captured).toBe(false);
  expect(handlers.size).toBe(0);
});
