type Point = { x: number; y: number };

const radius = 108, size = radius * 2, pitch = 14;
const opacity = [.035, .10, .21, .36, .55];
const bands = opacity.length;

type Dot = { x: number; y: number; ux: number; uy: number; distance: number; force: number };
const grids = new Map<number, Dot[][]>();

// A viewport-aligned grid has only pitch × pitch possible integer offsets.
// Cache its geometry by opacity band to paint the whole patch in five strokes.
function dotGrid(left: number, top: number): Dot[][] {
  const startX = Math.ceil(left / pitch) * pitch - left;
  const startY = Math.ceil(top / pitch) * pitch - top;
  const key = startY * pitch + startX;
  const existing = grids.get(key);
  if (existing) return existing;
  const groups = Array.from({ length: bands }, (): Dot[] => []);
  for (let y = startY; y < size; y += pitch) {
    for (let x = startX; x < size; x += pitch) {
      const dx = x - radius, dy = y - radius;
      const distance = Math.hypot(dx, dy);
      if (!distance || distance >= radius) continue;
      const proximity = 1 - distance / radius;
      groups[Math.floor(proximity * bands)].push({
        x, y, ux: dx / distance, uy: dy / distance, distance, force: proximity * proximity,
      });
    }
  }
  grids.set(key, groups);
  return groups;
}

// 浏览器和笔记库只共享局部笔触，窗口坐标和事件生命周期由各自的视图管理。
export { size as fieldSize, paint as paintField };
function paint(ctx: CanvasRenderingContext2D, left: number, top: number, wind: Point, twist: number) {
  const groups = dotGrid(left, top);
  ctx.clearRect(0, 0, size, size);
  groups.forEach((dots, i) => {
    ctx.beginPath();
    for (const { x, y, ux, uy, distance, force } of dots) {
      const drift = Math.max((24 - 44 * twist) * force, 19 * twist - distance);
      const swirl = 12 * force * twist;
      const px = x + ux * drift - uy * swirl + wind.x * force * .8;
      const py = y + uy * drift + ux * swirl + wind.y * force * .8;
      const tailX = 9 * (ux * (1 - twist) - uy * twist) + wind.x * .9;
      const tailY = 9 * (uy * (1 - twist) + ux * twist) + wind.y * .9;
      ctx.moveTo(px, py);
      ctx.lineTo(px + tailX * force + .15, py + tailY * force);
    }
    ctx.lineWidth = .95 + i * .22;
    ctx.globalAlpha = opacity[i];
    ctx.stroke();
  });
}

type Pane = {
  layer: HTMLElement;
  signal: AbortSignal;
  enabled(): boolean;
  item: string;
  icon: string;
};

export function mountSiteField(page: HTMLElement, pane?: Pane): () => void {
  const document = page.ownerDocument, window = document.defaultView!;
  const scope = pane ? page : document.documentElement;
  const item = pane?.item ?? ".site", icon = pane?.icon ?? ".site-mark";
  const signal = pane?.signal;
  const enabled = () => !signal?.aborted && (!pane || pane.enabled());
  const field = document.createElement("canvas");
  field.className = "site-field";
  field.setAttribute("aria-hidden", "true");
  field.style.width = field.style.height = size + "px";
  const brush = field.getContext("2d");
  if (!brush) return () => {};
  if (pane) pane.layer.append(field);
  else page.before(field);
  const motion = window.matchMedia("(prefers-reduced-motion: no-preference) and (forced-colors: none)");
  let pointer: Point | null = null, previous: Point | null = null;
  const wind = { x: 0, y: 0 };
  let link: Element | null = null, center: Point | null = null;
  let frame = 0, lastTime = 0, dragging = false;

  function schedule() {
    if (!frame && enabled() && motion.matches && !document.hidden && !dragging) frame = window.requestAnimationFrame(update);
  }
  function update(time: number) {
    frame = 0;
    if (!enabled() || (pane && !page.clientWidth)) { clear(); return; }
    if (link && !center) {
      const mark = link.querySelector(icon)?.getBoundingClientRect();
      if (mark) center = { x: mark.left + mark.width / 2, y: mark.top + mark.height / 2 };
    }
    const point = pointer ?? center;
    field.classList.toggle("visible", !!point);
    if (!point || !brush) return;
    const scale = Math.min(window.devicePixelRatio, 2);
    const pixels = Math.round(size * scale);
    if (pixels !== field.width || pixels !== field.height) {
      field.width = field.height = pixels;
      brush.setTransform(scale, 0, 0, scale, 0, 0);
      brush.strokeStyle = "#222";
      brush.lineCap = "round";
    }

    // One center throughout: near an icon the same dots spiral toward it;
    // farther along the row they part at the pointer again.
    const dx = center ? center.x - point.x : 0, dy = center ? center.y - point.y : 0;
    const proximity = center ? Math.max(0, 1 - Math.hypot(dx, dy) / radius) : 0;
    const twist = proximity * proximity * (3 - 2 * proximity);
    const origin = pane?.layer.getBoundingClientRect();
    const left = Math.round(point.x + dx * twist * .65 - radius - (origin?.left ?? 0));
    const top = Math.round(point.y + dy * twist * .65 - radius - (origin?.top ?? 0));
    if (pointer) {
      const elapsed = time - lastTime;
      const rate = 16 / Math.max(8, elapsed);
      const vx = previous && elapsed < 100 ? (pointer.x - previous.x) * rate : 0;
      const vy = previous && elapsed < 100 ? (pointer.y - previous.y) * rate : 0;
      const limit = Math.min(1, 15 / (Math.hypot(vx, vy) || 1));
      const decay = Math.exp(-Math.max(1, elapsed) / 32);
      wind.x = wind.x * decay + vx * limit * (1 - decay);
      wind.y = wind.y * decay + vy * limit * (1 - decay);
      previous = pointer;
      lastTime = time;
      if (Math.abs(wind.x) + Math.abs(wind.y) > .35) schedule();
    }
    field.style.transform = `translate3d(${left}px,${top}px,0) scale(var(--press-scale, 1))`;
    paint(brush, left, top, wind, twist);
  }
  function setLink(next: Element | null) {
    if (next !== link) { link = next; center = null; }
  }
  function point(event: PointerEvent) {
    if (!enabled() || !motion.matches || dragging) return;
    const next = event.target instanceof window.Element ? event.target.closest(item) : null;
    if (next === link && pointer?.x === event.clientX && pointer.y === event.clientY) return;
    pointer = { x: event.clientX, y: event.clientY };
    setLink(next);
    schedule();
  }
  function clear() {
    window.cancelAnimationFrame(frame);
    frame = 0;
    pointer = previous = null;
    wind.x = wind.y = 0;
    setLink(null);
    field.classList.remove("visible", "pressed");
  }
  function refresh() {
    if (!enabled() || !motion.matches || document.hidden || dragging) { clear(); return; }
    center = null;
    const hit = pointer ? document.elementFromPoint(pointer.x, pointer.y) : document.activeElement;
    if (pane && !page.contains(hit)) { clear(); return; }
    setLink(hit?.closest(pointer ? item : item + ":focus-visible") ?? null);
    schedule();
  }
  scope.addEventListener("pointermove", event => {
    if (event.pointerType !== "touch") point(event);
  }, { passive: true, signal });
  page.addEventListener("pointerdown", event => {
    point(event);
    field.classList.toggle("pressed", !!link);
  }, { signal });
  window.addEventListener("pointerup", event => {
    field.classList.remove("pressed");
    if (event.pointerType === "touch") clear();
  }, { signal });
  scope.addEventListener("pointerleave", clear, { signal });
  window.addEventListener("pointercancel", clear, { signal });
  page.addEventListener("focusin", event => {
    if (!(event.target instanceof window.Element) || !event.target.matches(item + ":focus-visible")) return;
    clear();
    setLink(event.target);
    schedule();
  }, { signal });
  page.addEventListener("focusout", () => { if (!pointer) clear(); }, { signal });
  page.addEventListener("dragstart", () => { dragging = true; clear(); }, { signal });
  document.addEventListener("dragend", () => { dragging = false; }, { signal });
  page.addEventListener("drop", () => { dragging = false; }, { signal });
  window.addEventListener("blur", clear, { signal });
  document.addEventListener("visibilitychange", refresh, { signal });
  if (pane) page.addEventListener("scroll", clear, { signal, passive: true });
  else window.addEventListener("scroll", refresh, { passive: true });
  window.addEventListener("resize", refresh, { signal });
  motion.addEventListener("change", refresh, { signal });
  signal?.addEventListener("abort", () => { clear(); field.remove(); }, { once: true });
  return refresh;
}
