// [INPUT] 已过滤的真实子图、当前交互目标和宿主显示比例。
// [OUTPUT] 椭圆轨道、知识网络与短暂的指针视差。由 HTML 按钮负责点击。
// [POS] 单个局部画布，视图不可见或动作结束即停帧。
// [PROTOCOL] 轨道只是导航，球内连线必须来自真实链接。隐藏和卸载时释放画布。
import { isWithin, tracks, type OrbitData } from "./orbit-data";

export type Highlight = { path?: string; lane?: number; folder?: string };
const tau = Math.PI * 2;

export function sky(canvas: HTMLCanvasElement, data: OrbitData, motion: boolean) {
  const doc = canvas.ownerDocument, win = doc.defaultView!;
  const area = canvas.parentElement!, ctx = canvas.getContext("2d");
  const reduced = win.matchMedia("(prefers-reduced-motion: reduce)");
  const abort = new AbortController(), { signal } = abort;
  let frame = 0, last = 0, visible = false, x = 0, y = 0, tx = 0, ty = 0;
  let current: Highlight = {};
  let colors: string[] = [], dark = false;
  const near = new Set<number>();
  const coords = data.points.map(p => ({ x: p.x, y: p.y }));

  function request() {
    if (!frame && visible && !doc.hidden && !signal.aborted) frame = win.requestAnimationFrame(step);
  }
  function step(time: number) {
    frame = 0;
    if (!ctx || !visible || doc.hidden || signal.aborted) return;
    const follow = 1 - Math.exp(-Math.min(64, last ? time - last : 16) / 65);
    last = time;
    x += (tx - x) * follow;
    y += (ty - y) * follow;
    if (Math.abs(tx - x) + Math.abs(ty - y) > .004) request();
    else { x = tx; y = ty; last = 0; }
    paint(ctx);
  }
  function paint(c: CanvasRenderingContext2D) {
    const k = canvas.width / 460;
    c.setTransform(k, 0, 0, k, canvas.width / 2, canvas.height / 2);
    c.clearRect(-230, -230, 460, 460);
    const active = current.path || current.folder;
    const ink = dark ? "#bdc8e7" : "#495f8e";
    const glow = c.createRadialGradient(-24 + x * 12, -25 + y * 12, 0, 0, 0, 123);
    glow.addColorStop(0, dark ? "#373f597a" : "#dae6fa80");
    glow.addColorStop(.88, dark ? "#34457132" : "#d9e0fc55");
    glow.addColorStop(1, dark ? "#2d3b5900" : "#dae6fa00");
    c.globalAlpha = 1;
    c.fillStyle = glow;
    c.fillRect(-124, -124, 248, 248);
    // 轨道和按钮使用同一套椭圆参数，转动只作用于球体内部。
    tracks.forEach(({ angle, a, b }, lane) => {
      c.strokeStyle = colors[lane]; c.lineWidth = lane === current.lane ? 1.8 : 1;
      for (const side of [0, 1]) {
      c.globalAlpha = current.lane === undefined ? (side ? .68 : .45) : lane === current.lane ? .96 : .2;
        c.beginPath(); c.ellipse(0, 0, a, b, angle, side * Math.PI, (side + 1) * Math.PI);
        c.stroke();
      }
    });
    data.points.forEach((p, i) => {
      const depth = p.hub ? 0 : Math.sqrt(Math.max(0, 1 - (p.x * p.x + p.y * p.y) / 13100));
      coords[i].x = p.x + depth * x * 9;
      coords[i].y = p.y + depth * y * 8;
    });
    for (const highlight of [false, true]) {
      if (highlight && !active) break;
      c.strokeStyle = highlight ? colors[current.lane ?? 0] : ink;
      c.lineWidth = highlight ? 1.15 : .72;
      c.globalAlpha = highlight ? .73 : active ? .09 : .25;
      c.beginPath();
      for (const [i, j] of data.edges) {
        if ((near.has(i) || near.has(j)) !== highlight) continue;
        c.moveTo(coords[i].x, coords[i].y); c.lineTo(coords[j].x, coords[j].y);
      }
      c.stroke();
    }
    data.points.forEach((p, i) => {
      const { x, y } = coords[i], hot = near.has(i);
      c.fillStyle = hot ? colors[current.lane ?? 0] : ink;
      c.globalAlpha = hot ? 1 : active ? .32 : .8;
      c.beginPath(); c.arc(x, y, p.hub ? 3.5 : hot ? 2.15 : 1 + Math.min(1.35, p.degree * .09), 0, tau); c.fill();
    });
    c.globalAlpha = 1;
  }
  function highlight(value: Highlight) {
    current = value;
    near.clear();
    data.points.forEach((p, i) => {
      if (p.path === value.path || (value.folder && isWithin(p.path, value.folder)) ||
        (value.lane !== undefined && !value.path && data.lanes[value.lane].includes(p.path))) near.add(i);
    });
    request();
  }
  function resize() {
    const width = canvas.clientWidth;
    visible = width > 0 && !doc.hidden;
    if (!visible) {
      win.cancelAnimationFrame(frame); frame = last = 0;
      x = y = tx = ty = 0;
      canvas.width = canvas.height = 1;
      return;
    }
    const pixels = Math.min(1250, Math.round(width * Math.min(2, win.devicePixelRatio)));
    if (canvas.width !== pixels) canvas.width = canvas.height = pixels;
    dark = doc.body.classList.contains("theme-dark");
    const css = win.getComputedStyle(area);
    colors = tracks.map((_, i) => css.getPropertyValue("--orbit-" + i).trim());
    request();
  }
  area.addEventListener("pointermove", e => {
    if (!motion || reduced.matches || e.pointerType === "touch" || !visible) return;
    const r = area.getBoundingClientRect();
    tx = (e.clientX - r.left) * 2 / r.width - 1;
    ty = (e.clientY - r.top) * 2 / r.height - 1;
    request();
  }, { signal, passive: true });
  function reset() { tx = ty = 0; if (reduced.matches) x = y = 0; highlight({}); }
  area.addEventListener("pointerleave", reset, { signal });
  reduced.addEventListener("change", reset, { signal });
  win.addEventListener("blur", reset, { signal });
  doc.addEventListener("visibilitychange", resize, { signal });
  // 观察固定舞台，在下一帧更新位图，避免在尺寸通知里再次改变画布。
  let pendingSize = 0;
  const observer = new ResizeObserver(() => {
    if (!pendingSize) pendingSize = win.requestAnimationFrame(() => {
      pendingSize = 0;
      if (!signal.aborted) resize();
    });
  });
  observer.observe(area);
  resize();
  const theme = new MutationObserver(() => {
    if (dark !== doc.body.classList.contains("theme-dark")) resize();
  });
  theme.observe(doc.body, { attributes: true, attributeFilter: ["class"] });
  return { highlight, destroy() {
    abort.abort(); observer.disconnect(); theme.disconnect();
    win.cancelAnimationFrame(frame);
    win.cancelAnimationFrame(pendingSize);
    canvas.width = canvas.height = 1;
  } };
}
