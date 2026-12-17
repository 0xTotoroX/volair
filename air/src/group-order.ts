// [INPUT]: 首页分组标题的点击、拖放与键盘取消。
// [OUTPUT]: 通知首页交换两个显示位置。
// [POS]: 分组交互与旧顺序键，保存由 site-bookmarks 统一处理。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";

// The occurrence distinguishes two imported groups with the same title.
export function groupKeys(groups: BookmarkBundle["lists"]): string[] {
  const occurrences = new Map<string, number>();
  return groups.map(({ title }) => {
    const n = occurrences.get(title) ?? 0;
    occurrences.set(title, n + 1);
    return JSON.stringify([title, n]);
  });
}

export function groupOrder(directory: HTMLElement, onSwap: (a: number, b: number, keyboard: boolean) => void) {
  let selected: HTMLElement | null = null;
  let dragged: HTMLElement | null = null;
  let over: HTMLElement | null = null;
  const handle = (node: EventTarget | null) => node instanceof Element ? node.closest<HTMLButtonElement>(".group-handle") : null;
  const group = (node: EventTarget | null) => node instanceof Element ? node.closest<HTMLElement>(".group") : null;

  function reset() {
    selected?.querySelector("button")?.setAttribute("aria-pressed", "false");
    dragged?.classList.remove("dragging");
    over?.classList.remove("drop-target");
    selected = dragged = over = null;
  }
  function swap(source: HTMLElement, dest: HTMLElement, keyboard: boolean) {
    const groups = Array.from(directory.children);
    const a = groups.indexOf(source), b = groups.indexOf(dest);
    reset();
    if (a >= 0 && b >= 0 && a !== b) onSwap(a, b, keyboard);
  }

  directory.addEventListener("dragstart", event => {
    const source = handle(event.target);
    if (!source?.draggable || !event.dataTransfer) return;
    reset();
    dragged = group(source);
    dragged?.classList.add("dragging");
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("application/x-air-group", "move");
  });
  directory.addEventListener("dragover", event => {
    if (!dragged || !event.dataTransfer) return;
    const dest = group(event.target);
    if (dest !== over) {
      over?.classList.remove("drop-target");
      over = dest;
      if (over !== dragged) over?.classList.add("drop-target");
    }
    if (dest && dest !== dragged) {
      event.preventDefault();
      event.dataTransfer.dropEffect = "move";
    }
  });
  directory.addEventListener("dragleave", event => {
    if (event.relatedTarget instanceof Node && over?.contains(event.relatedTarget)) return;
    over?.classList.remove("drop-target");
    over = null;
  });
  directory.addEventListener("drop", event => {
    if (!dragged) return;
    event.preventDefault();
    const dest = group(event.target);
    if (dest) swap(dragged, dest, false);
    else reset();
  });
  directory.addEventListener("dragend", reset);
  directory.addEventListener("click", event => {
    const target = group(handle(event.target));
    if (!target) { reset(); return; }
    if (selected) swap(selected, target, event.detail === 0);
    else {
      selected = target;
      handle(event.target)?.setAttribute("aria-pressed", "true");
    }
  });
  document.addEventListener("keydown", event => { if (event.key === "Escape") reset(); });
  return { reset };
}
