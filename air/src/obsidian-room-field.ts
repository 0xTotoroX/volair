// Paint only the small patch of the dot field touched by the pointer.
export function addRoomField(main: HTMLElement): void {
  const field = main.createDiv({ cls: "air-field", attr: { "aria-hidden": "true" } });
  const patch = field.createEl("canvas");
  const context = patch.getContext("2d");
  if (!context) return;
  const motion = window.matchMedia("(prefers-reduced-motion: no-preference) and (hover: hover)");
  const size = 252, pitch = 18, radius = 98;
  let pointerX = 0, pointerY = 0, frame = 0;

  function draw(): void {
    frame = 0;
    if (!context || !main.isConnected || !motion.matches) return;
    const bounds = field.getBoundingClientRect();
    const x = pointerX - bounds.left, y = pointerY - bounds.top;
    const left = Math.floor(x / pitch) * pitch - size / 2;
    const top = Math.floor(y / pitch) * pitch - size / 2;
    const scale = Math.min(window.devicePixelRatio, 2);
    const pixels = Math.round(size * scale);
    if (patch.width !== pixels || patch.height !== pixels) patch.width = patch.height = pixels;
    context.setTransform(scale, 0, 0, scale, 0, 0);
    context.clearRect(0, 0, size, size);
    context.strokeStyle = getComputedStyle(field).color;
    context.lineCap = "round";
    for (let row = pitch / 2; row < size; row += pitch) {
      for (let col = pitch / 2; col < size; col += pitch) {
        const dx = col + left - x, dy = row + top - y;
        const dist = Math.hypot(dx, dy);
        const power = Math.max(0, 1 - dist / radius) ** 2;
        const ux = dx / (dist || 1), uy = dy / (dist || 1);
        const sx = col + ux * power * 12, sy = row + uy * power * 12;
        context.lineWidth = 1.2 + power * 0.65;
        context.globalAlpha = 0.15 + power * 0.45;
        context.beginPath();
        context.moveTo(sx, sy);
        context.lineTo(sx + ux * power * 9 + .05, sy + uy * power * 9);
        context.stroke();
      }
    }
    patch.style.transform = `translate(${left}px, ${top}px)`;
    field.classList.add("is-active");
  }
  function clear(): void {
    cancelAnimationFrame(frame);
    frame = 0;
    field.classList.remove("is-active");
  }
  main.addEventListener("pointermove", event => {
    if (!motion.matches || event.pointerType === "touch") { clear(); return; }
    pointerX = event.clientX;
    pointerY = event.clientY;
    if (!frame) frame = requestAnimationFrame(draw);
  });
  main.addEventListener("pointerleave", clear);
  main.addEventListener("pointercancel", clear);
}
