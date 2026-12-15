// [INPUT] 单栏的指针、目录行及本机跨应用拖放能力。
// [OUTPUT] 库内跟手预览、落点与边缘滚动，越界时交给原生文件拖放。
// [POS] 仅处理手势，不移动文件。跨应用开关通过按宿主注册的回调生效。
// [PROTOCOL] 只响应真实主键。结束、取消、切换窗口或卸载均移除预览和监听。
import type { App, TAbstractFile } from "obsidian";
import type { FeatureScope } from "../features";

type Export = (entry:TAbstractFile) => void;
const exporters = new WeakMap<App, Export>();
export function provideDrag(scope:FeatureScope, send:Export) {
  exporters.set(scope.app, send);
  scope.register(()=>{ if(exporters.get(scope.app)===send) exporters.delete(scope.app); });
}
export function exporter(app:App) { return exporters.get(app); }

export function beyond(list:DOMRect, x:number, y:number, win:Pick<Window,"innerWidth"|"innerHeight">) {
  // 经过列表顶部或底部时继续滚动。触碰窗口边缘时无需等下一个窗外事件。
  return x < list.left || x > list.right || x <= 1 || x >= win.innerWidth-1 || y <= 1 || y >= win.innerHeight-1;
}

type Gesture = {
  start():boolean;
  hover(row:HTMLElement|null, y:number):void;
  drop(row:HTMLElement, y:number):void;
  outside():void;
  end():void;
};

export function trackPointer(down:PointerEvent, row:HTMLElement, list:HTMLElement, handlers:Gesture) {
  const doc=row.ownerDocument, win=doc.defaultView!;
  const {pointerId,clientX:x,clientY:y}=down;
  // 同一个快速移动事件仍可能触发 Chromium 的 dragstart；等下一次按下再决定拖动方式。
  row.draggable=false;
  let started=false, disposed=false, frame=0, ghost:HTMLElement|undefined;
  let cx=x,cy=y;
  const hit=()=>{
    const target=doc.elementFromPoint(cx,cy)?.closest<HTMLElement>(".air-n-row");
    return target && list.contains(target) ? target : null;
  };
  function dispose() {
    if(disposed)return;
    disposed=true;
    win.cancelAnimationFrame(frame);
    ghost?.remove();
    win.removeEventListener("pointermove",move,true);
    win.removeEventListener("pointerup",up,true);
    win.removeEventListener("pointercancel",cancel,true);
    win.removeEventListener("blur",cancel);
    win.removeEventListener("keydown",escape,true);
    row.removeEventListener("lostpointercapture",cancel);
    if(row.hasPointerCapture(pointerId))row.releasePointerCapture(pointerId);
  }
  function cancel() { dispose(); handlers.end(); }
  function escape(e:KeyboardEvent) {
    if(e.key==="Escape"){ e.preventDefault();e.stopPropagation();cancel(); }
  }
  function draw() {
    frame=0;
    if(!ghost||disposed)return;
    const rect=list.getBoundingClientRect();
    const top=cy-rect.top,bottom=rect.bottom-cy;
    const speed=Math.min(12,Math.max(0,(28-Math.min(top,bottom))/2));
    if(speed){
      const scroll=list.scrollTop;
      list.scrollTop+=top<bottom?-speed:speed;
      if(scroll!==list.scrollTop)frame=win.requestAnimationFrame(draw);
    }
    ghost.style.transform="translate3d("+Math.round(cx+12)+"px,"+Math.round(cy+10)+"px,0)";
    handlers.hover(hit(),cy);
  }
  function move(e:PointerEvent) {
    if(e.pointerId!==pointerId||!e.isTrusted)return;
    if(!(e.buttons&1)||!row.isConnected)return cancel();
    cx=e.clientX;cy=e.clientY;
    if(!started) {
      if(Math.hypot(cx-x,cy-y)<5)return;
      if(!handlers.start())return cancel();
      started=true;
      try {
        if(!row.hasPointerCapture(pointerId))row.setPointerCapture(pointerId);
      } catch { return cancel(); }
      ghost=doc.createElement("div");
      ghost.className="air-n-drag-preview";
      ghost.setAttribute("aria-hidden","true");
      const icon=row.querySelector(".air-n-icon svg");
      if(icon)ghost.append(icon.cloneNode(true));
      const label=doc.createElement("span");
      label.textContent=row.querySelector(".air-n-label > div")?.textContent??row.title;
      ghost.append(label);
      ghost.style.transform="translate3d("+Math.round(cx+12)+"px,"+Math.round(cy+10)+"px,0)";
      doc.body.append(ghost);
    }
    e.preventDefault();
    if(beyond(list.getBoundingClientRect(),cx,cy,win)) {
      // 原生拖动可能不再回送 pointerup，交接前收回 DOM 资源。
      dispose();
      try {handlers.outside();} finally {handlers.end();}
      return;
    }
    if(!frame)frame=win.requestAnimationFrame(draw);
  }
  function up(e:PointerEvent){
    if(e.pointerId!==pointerId)return;
    cx=e.clientX;cy=e.clientY;
    const target=started ? hit():null;
    dispose();
    if(target && e.isTrusted)handlers.drop(target,cy);
    else handlers.end();
  }
  win.addEventListener("pointermove",move,true);
  win.addEventListener("pointerup",up,true);
  win.addEventListener("pointercancel",cancel,true);
  win.addEventListener("blur",cancel);
  win.addEventListener("keydown",escape,true);
  row.addEventListener("lostpointercapture",cancel);
  return dispose;
}
