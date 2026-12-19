// [INPUT] 当前网页可见的图片、指针停留和可选的 Alt 辅助键。
// [OUTPUT] 不拦截鼠标的临时大图，离开、滚动、页面失焦或停用即移除。
// [POS] 浏览器图片预览。只用网页声明的图片，绝不遍历链接或上传。
// [PROTOCOL] 变更时复查快速换图、延迟加载、缩略图及原始链接点击。
export function sourceFor(image: HTMLImageElement): string {
  const current = image.currentSrc || image.src;
  if (!current) return "";
  // 只提取带唯一宽度或倍率描述符的常规图片候选。复杂集合沿用浏览器选中的地址。
  if (!image.srcset || image.srcset.includes("data:") || image.closest("picture")) return current;
  let best = 0;
  let source = current;
  const original = URL.parse(current, image.baseURI);
  for (const item of image.srcset.split(",")) {
    const match = /^(\S+)\s+(\d+(?:\.\d+)?)(w|x)$/.exec(item.trim());
    if (!match) return current;
    const candidate = URL.parse(match[1], image.baseURI);
    if (!candidate || candidate.origin !== original?.origin || !/^https?:$/.test(candidate.protocol)
      || candidate.username || candidate.password) continue;
    const size = Number(match[2]) * (match[3] === "x" ? image.width : 1);
    if (size > best) {
      best = size;
      source = candidate.href;
    }
  }
  return source;
}

export function placement(rect:DOMRectReadOnly, width:number, height:number, vw:number, vh:number) {
  const gap = 14;
  const spaces = [
    {w:vw-rect.right-2*gap, h:vh-2*gap, x:rect.right+gap},
    {w:rect.left-2*gap, h:vh-2*gap, x:gap},
    {w:vw-2*gap, h:vh-rect.bottom-2*gap, y:rect.bottom+gap},
    {w:vw-2*gap, h:rect.top-2*gap, y:gap},
  ];
  const maxWidth = Math.min(vw * 0.75, Math.max(width, rect.width * 2));
  const maxHeight = Math.min(vh * 0.86, Math.max(height, rect.height * 2));
  function fit(area: {w:number; h:number}) {
    return Math.min(area.w / width, area.h / height, maxWidth / width, maxHeight / height);
  }
  const area = spaces.sort((a,b) => fit(b) - fit(a))[0];
  let scale = fit(area);
  const overlaps = scale * width < rect.width * 1.12 && scale * height < rect.height * 1.12;
  if (overlaps) scale = fit({w:vw-2*gap,h:vh-2*gap});
  const w = Math.round(width * scale), h = Math.round(height * scale);
  if (w < 1 || h < 1 || (w <= rect.width * 1.1 && h <= rect.height * 1.1)) return null;
  const centerX = rect.left + (rect.width - w) / 2;
  const centerY = rect.top + (rect.height - h) / 2;
  const x = overlaps ? (vw-w)/2 : area.x === gap ? rect.left-w-gap : area.x ?? centerX;
  const y = overlaps ? (vh-h)/2 : area.y === gap ? rect.top-h-gap : area.y ?? centerY;
  return {x:Math.max(gap,Math.min(x,vw-w-gap)),y:Math.max(gap,Math.min(y,vh-h-gap)),w,h};
}

export function openImages({requireAlt}:{requireAlt:boolean}, signal:AbortSignal, close:()=>void) {
  let target: HTMLImageElement | null = null;
  let host: HTMLElement | undefined;
  let timer: number | undefined;
  let pending: HTMLImageElement | undefined;
  let visible: AbortController | undefined;
  const clear = () => {
    visible?.abort();
    visible = undefined;
    if (timer !== undefined) clearTimeout(timer);
    timer = undefined;
    if (pending) pending.onload = pending.onerror = null;
    pending = undefined;
    host?.remove();
    host = undefined;
  };
  const reset = () => { target = null; clear(); };

  function show(image:HTMLImageElement) {
    if (host || pending || timer !== undefined) return;
    timer = window.setTimeout(() => {
      timer = undefined;
      if (!image.isConnected || image !== target || signal.aborted) return;
      const rect = image.getBoundingClientRect();
      if (Math.min(rect.width, rect.height) < 36 || Math.max(rect.width, rect.height) < 64) return;
      const src = sourceFor(image);
      if (!src || !/^(?:https?:|blob:|data:image\/)/i.test(src)) return;
      const big = new Image();
      pending = big;
      big.alt = "";
      big.decoding = "async";
      big.referrerPolicy = "no-referrer";
      big.onload = () => {
        if (pending !== big || target !== image || !image.isConnected || signal.aborted) return;
        if (sourceFor(image) !== src) return reset();
        if (!big.naturalWidth || !big.naturalHeight) return clear();
        const pos = placement(image.getBoundingClientRect(),big.naturalWidth,big.naturalHeight,innerWidth,innerHeight);
        if (!pos) return clear();
        host = document.createElement("div");
        host.dataset.airPreview = "";
        host.setAttribute("aria-hidden","true");
        const props = {
          all:"initial", position:"fixed", left:pos.x+"px", top:pos.y+"px", width:pos.w+"px", height:pos.h+"px",
          display:"block","pointer-events":"none", "z-index":"2147483647",
        };
        for (const [key,val] of Object.entries(props)) host.style.setProperty(key,val,"important");
        big.style.cssText = "display:block;width:100%;height:100%;background:Canvas;border-radius:4px;outline:1px solid #8884";
        host.attachShadow({mode:"closed"}).append(big);
        document.documentElement.append(host);
        // 原图被替换时可能没有 pointerout。只在大图可见期间监听原图及其祖先。
        visible = new AbortController();
        const guard = visible.signal;
        const changed = () => {
          if (!image.isConnected || !image.matches(":hover") || sourceFor(image) !== src) reset();
        };
        const observer = new MutationObserver(changed);
        observer.observe(image,{attributes:true,attributeFilter:["src","srcset","sizes","hidden","style","class"]});
        for (let ancestor: Node | null = image.parentNode; ancestor; ancestor = ancestor.parentNode) {
          observer.observe(ancestor,{childList:true});
        }
        guard.addEventListener("abort", () => observer.disconnect(), {once:true});
        document.addEventListener("pointermove", e => {
          if (!e.composedPath().includes(image)) reset();
        }, {passive:true,capture:true,signal:guard});
      };
      big.onerror = () => {
        const fallback = image.currentSrc || image.src;
        if (pending !== big || !fallback || big.src === fallback) return clear();
        big.onerror = clear;
        big.src = fallback;
      };
      big.src = src;
    }, 180);
  }

  const options = {capture:true, passive:true, signal};
  document.addEventListener("pointerover", e => {
    if (!chrome.runtime?.id) return close();
    if (e.pointerType === "touch" || e.buttons) return;
    const image = e.composedPath().find(el => el instanceof HTMLImageElement);
    if (!(image instanceof HTMLImageElement) || image === target) return;
    reset();
    target = image;
    if (!requireAlt || e.altKey) show(image);
  }, options);
  document.addEventListener("pointerout", e => {
    if (target && e.composedPath().includes(target)) reset();
  }, options);
  document.addEventListener("keydown", e => {
    if (e.key === "Escape") reset();
    if (requireAlt && e.key === "Alt" && target) show(target);
  }, options);
  document.addEventListener("keyup", e => { if (requireAlt && e.key === "Alt") clear(); }, options);
  for (const name of ["blur", "resize", "scroll", "pointerdown", "pointercancel", "visibilitychange"]) {
    window.addEventListener(name, reset, options);
  }
  signal.addEventListener("abort", reset, {once:true});
  return (settings: {requireAlt:boolean}) => {
    if (settings.requireAlt !== requireAlt) reset();
    requireAlt = settings.requireAlt;
  };
}
