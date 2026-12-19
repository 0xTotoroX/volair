// [INPUT] 窗口越过显示器可用区域的距离、页面缩放和可视区域。
// [OUTPUT] 面板距右上边缘的留白及可用宽高，单位为 CSS 像素。
// [POS] 仅在面板打开时计算，不移动浏览器窗口，不持久化屏幕信息。
// [PROTOCOL] 先求屏幕与可视区域的交集，再确定圆角面板边界。
export type Viewport = {
  width:number; height:number; left:number; top:number;
  viewWidth:number; viewHeight:number;
  clippedRight:number; clippedTop:number; clippedBottom:number;
};
export function panelPosition(view:Viewport,zoom:number) {
  // 侧栏和停靠的开发者工具会占用外窗宽度。先保证按钮能完整排进网页，
  // 再在余下的空间中避开屏幕外侧，避免重复扣除已经被压窄的宽度。
  const visibleWidth = Math.min(view.viewWidth,view.width-view.left);
  const available = view.width-view.left-view.clippedRight/zoom;
  const usable = Math.min(visibleWidth,Math.max(248,available));
  const gap = usable < 300 ? 8 : 14;
  const top = Math.max(view.top,view.clippedTop/zoom);
  const bottom = Math.min(view.top+view.viewHeight,view.height-view.clippedBottom/zoom);
  return {
    right:view.width-view.left-usable+gap,
    top:top+12,
    width:Math.max(0,Math.min(304,usable-2*gap)),
    maxHeight:Math.max(60,bottom-top-24),
  };
}

export function placePanel(element:HTMLElement,zoom:number) {
  const frame = window.screen as Screen & {availLeft?:number;availTop?:number};
  const screenTop = frame.availTop ?? 0;
  const view = window.visualViewport;
  const width = document.documentElement.clientWidth || innerWidth;
  const height = document.compatMode === "BackCompat" ? innerHeight : document.documentElement.clientHeight || innerHeight;
  const clippedRight = Math.max(0,window.screenX+outerWidth-((frame.availLeft ?? 0)+frame.availWidth));
  const clippedTop = Math.max(0,screenTop-window.screenY-Math.max(0,outerHeight-innerHeight*zoom));
  const clippedBottom = Math.max(0,window.screenY+outerHeight-(screenTop+frame.availHeight));
  const box = panelPosition({
    width,height,left:view?.offsetLeft ?? 0,top:view?.offsetTop ?? 0,
    viewWidth:view?.width ?? width,viewHeight:view?.height ?? height,
    clippedRight,clippedTop,clippedBottom,
  },zoom);
  element.style.right = box.right+"px";
  element.style.top = box.top+"px";
  element.style.width = box.width+"px";
  element.style.maxHeight = box.maxHeight+"px";
  element.classList.toggle("narrow",box.width < 270);
  return !!(clippedRight || clippedTop || clippedBottom);
}
