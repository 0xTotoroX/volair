// Keep the gesture local to one map; external file drags remain Obsidian's.
export function bindRoomOrder(map: HTMLElement, swap: (from: string, to: string) => Promise<void>): void {
  let source: HTMLElement | null = null;
  let target: HTMLElement | null = null;
  const closest = (node: EventTarget | null, selector: string) =>
    (node as Element | null)?.closest?.<HTMLElement>(selector) ?? null;

  function reset() {
    source?.classList.remove("is-dragging");
    target?.classList.remove("is-drop-target");
    source = target = null;
  }

  map.addEventListener("dragstart", event => {
    const door = closest(event.target, ".air-room-open, .air-orbit-door");
    if (!door || !event.dataTransfer) return;
    reset();
    source = door.closest<HTMLElement>(".air-room, .air-orbit-group");
    source?.classList.add("is-dragging");
    event.dataTransfer.setData("application/x-air-room", "swap");
    event.dataTransfer.effectAllowed = "move";
    event.stopPropagation();
  });
  map.addEventListener("dragover", event => {
    if (!source || !event.dataTransfer) return;
    const room = closest(event.target, ".air-room, .air-orbit-group");
    const next = room === source ? null : room;
    if (target !== next) {
      target?.classList.remove("is-drop-target");
      target = next;
      target?.classList.add("is-drop-target");
    }
    event.preventDefault();
    event.stopPropagation();
    event.dataTransfer.dropEffect = next ? "move" : "none";
  });
  map.addEventListener("dragleave", event => {
    if (target && !target.contains(event.relatedTarget as Node | null)) {
      target.classList.remove("is-drop-target");
      target = null;
    }
  });
  map.addEventListener("drop", event => {
    if (!source) return;
    event.preventDefault();
    event.stopPropagation();
    const to = closest(event.target, ".air-room")?.dataset.path;
    const from = source.dataset.path;
    reset();
    if (from && to && from !== to) void swap(from, to);
  });
  map.addEventListener("dragend", reset);
}
