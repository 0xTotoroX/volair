import type { BookmarkBundle } from "./types";
import { GROUP_ORDER, migrateBrowserOrder } from "./browser-migration";
import { applySavedOrder } from "./utils";

// The occurrence distinguishes two imported groups with the same title.
export function groupKeys(groups: BookmarkBundle["lists"]): string[] {
  const occurrences = new Map<string, number>();
  return groups.map(({ title }) => {
    const n = occurrences.get(title) ?? 0;
    occurrences.set(title, n + 1);
    return JSON.stringify([title, n]);
  });
}

function decodeOrder(json: string | null): string[] {
  try {
    const value: unknown = JSON.parse(json ?? "null");
    return Array.isArray(value) ? value.filter((key): key is string => typeof key === "string") : [];
  } catch { return []; }
}

export function groupOrder(directory: HTMLElement, onOrder: (keys: string[]) => void) {
  let saved: string[] = [];
  try { saved = decodeOrder(migrateBrowserOrder(localStorage)); } catch { /* Use source order if storage is blocked. */ }
  let sourceKeys: string[] = [];
  let keys: string[] = [];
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
    const a = keys.indexOf(source.dataset.groupKey!), b = keys.indexOf(dest.dataset.groupKey!);
    reset();
    if (a < 0 || b < 0 || a === b) return;
    [keys[a], keys[b]] = [keys[b], keys[a]];
    saved = [...keys];
    try { localStorage.setItem(GROUP_ORDER, JSON.stringify(saved)); } catch { /* Still reorder this tab. */ }
    onOrder(keys);
    if (keyboard) source.querySelector("button")?.focus();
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
  window.addEventListener("storage", event => {
    if (event.key !== GROUP_ORDER && event.key !== null) return;
    saved = decodeOrder(event.newValue);
    reset();
    keys = applySavedOrder(sourceKeys, saved);
    onOrder(keys);
  });
  return {
    reset,
    load(input: string[]) {
      reset();
      sourceKeys = input;
      keys = applySavedOrder(input, saved);
      onOrder(keys);
    },
  };
}
