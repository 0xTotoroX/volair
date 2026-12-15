// [INPUT] 首页可见范围、鼠标位置、无障碍与拖放状态。
// [OUTPUT] 仅在鼠标附近绘制浏览器同款笔触，驱动悬停房间的空间投影和回位。
// [POS] 每页一个按需运行的帧循环，重新渲染或关闭视图时释放。
// [PROTOCOL] 静止、失焦、隐藏和拖放时不持续绘制。动效不移动按钮热区。
import { fieldSize, paintField } from "./site-field";
import { RoomMotion, aim, rest, type Point, type Pose } from "./obsidian-room-model";

export type RoomScene = { room: HTMLElement; draw(pose: Pose): void };

export function addRoomField(main: HTMLElement, scenes: RoomScene[]): () => void {
  const doc = main.ownerDocument, win = doc.defaultView!;
  const events = new AbortController(), signal = events.signal;
  const motion = win.matchMedia("(prefers-reduced-motion: no-preference) and (hover: hover) and (forced-colors: none)");
  const canvas = main.createDiv({ cls: "air-field", attr: { "aria-hidden": "true" } }).createEl("canvas");
  const brush = canvas.getContext("2d");
  canvas.style.width = canvas.style.height = fieldSize + "px";
  const active = new Map<RoomScene, RoomMotion>();
  const wind = { x: 0, y: 0 };
  let point: Point | null = null, previous: Point | null = null;
  let target: RoomScene | undefined, icon: HTMLElement | null = null;
  let frame = 0, lastTime = 0, fade = 0, fresh = false;

  function schedule() {
    if (!frame && !signal.aborted) frame = win.requestAnimationFrame(update);
  }

  function paint(point: Point, bounds: DOMRect, elapsed: number) {
    if (!brush) return;
    const radius = fieldSize / 2;
    const mark = icon?.getBoundingClientRect();
    const dx = mark ? mark.left + mark.width / 2 - point.x : 0;
    const dy = mark ? mark.top + mark.height / 2 - point.y : 0;
    const near = mark ? Math.max(0, 1 - Math.hypot(dx, dy) / radius) : 0;
    const twist = near * near * (3 - 2 * near);
    const left = Math.round(point.x - bounds.left + dx * twist * .65 - radius);
    const top = Math.round(point.y - bounds.top + dy * twist * .65 - radius);
    const pixels = Math.round(fieldSize * Math.min(win.devicePixelRatio, 2));
    if (canvas.width !== pixels || canvas.height !== pixels) {
      canvas.width = canvas.height = pixels;
      brush.setTransform(pixels / fieldSize, 0, 0, pixels / fieldSize, 0, 0);
      brush.strokeStyle = "#222";
      brush.lineCap = "round";
    }
    const rate = 16 / Math.max(8, elapsed);
    const vx = previous && elapsed < 100 ? (point.x - previous.x) * rate : 0;
    const vy = previous && elapsed < 100 ? (point.y - previous.y) * rate : 0;
    const limit = Math.min(1, 15 / (Math.hypot(vx, vy) || 1));
    const decay = Math.exp(-elapsed / 32);
    wind.x = wind.x * decay + vx * limit * (1 - decay);
    wind.y = wind.y * decay + vy * limit * (1 - decay);
    previous = point;
    canvas.style.transform = "translate3d(" + left + "px," + top + "px,0)";
    canvas.classList.add("is-active");
    paintField(brush, left, top, wind, twist);
    if (Math.hypot(wind.x, wind.y) > .35) schedule();
  }

  function update(time: number) {
    frame = 0;
    if (!main.isConnected || !motion.matches || doc.hidden || !main.clientWidth) { reset(); return; }
    const elapsed = lastTime ? Math.max(1, time - lastTime) : 16;
    lastTime = time;
    const rect = target?.room.getBoundingClientRect();
    const goal = point && rect?.width && rect.height
      ? aim((point.x - rect.left) / rect.width * 2 - 1, (point.y - rect.top) / rect.height * 2 - 1) : rest;
    if (point && (fresh || Math.hypot(wind.x, wind.y) > .35)) paint(point, main.getBoundingClientRect(), elapsed);
    fresh = false;
    for (const [scene, spring] of active) {
      const moving = spring.step(scene === target ? goal : rest, elapsed);
      scene.draw(spring.pose);
      if (moving) schedule();
      else if (scene !== target) active.delete(scene);
    }
  }

  function move(event: PointerEvent) {
    if (!motion.matches || event.pointerType === "touch" || event.buttons) { reset(); return; }
    const node = event.target as HTMLElement;
    const room = node.closest(".air-room");
    target = scenes.find(scene => scene.room === room);
    if (target && !active.has(target)) {
      active.set(target, new RoomMotion());
      if (!frame) lastTime = 0;
    }
    icon = node.closest(".air-exhibit")?.querySelector(".air-object") ?? null;
    point = { x: event.clientX, y: event.clientY };
    fresh = true;
    win.clearTimeout(fade);
    fade = win.setTimeout(() => canvas.classList.remove("is-active"), 300);
    schedule();
  }

  function leave() {
    point = previous = icon = null;
    target = undefined;
    wind.x = wind.y = 0;
    fresh = false;
    win.clearTimeout(fade);
    canvas.classList.remove("is-active");
    if (active.size) { if (!frame) lastTime = 0; schedule(); }
  }

  function reset() {
    leave();
    win.cancelAnimationFrame(frame);
    frame = lastTime = 0;
    for (const scene of active.keys()) scene.draw(rest);
    active.clear();
  }

  main.classList.add("air-motion");
  main.addEventListener("pointermove", move, { signal, passive: true });
  main.addEventListener("pointerleave", leave, { signal });
  main.addEventListener("pointercancel", reset, { signal });
  main.addEventListener("dragstart", reset, { signal, capture: true });
  main.parentElement?.addEventListener("scroll", reset, { signal, passive: true });
  motion.addEventListener("change", reset, { signal });
  doc.addEventListener("visibilitychange", reset, { signal });
  win.addEventListener("blur", reset, { signal });
  win.addEventListener("resize", reset, { signal });
  return () => { events.abort(); reset(); };
}
