// [INPUT]: 空白新标签页宿主既有浏览器存储。
// [OUTPUT]: 将旧分组顺序一次性复制到 Air 的键。
// [POS]: 只在保留原扩展身份的升级中读取旧键。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
const LEGACY_GROUP_ORDER = "chibi.group-order.v1";
export const GROUP_ORDER = "air.groupOrder.v1";

export function migrateBrowserOrder(storage: Pick<Storage, "getItem" | "setItem">): string | null {
  const saved = storage.getItem(GROUP_ORDER);
  if (saved !== null) return saved;
  const legacy = storage.getItem(LEGACY_GROUP_ORDER);
  if (legacy === null) return null;
  const order: unknown = JSON.parse(legacy);
  if (!Array.isArray(order) || !order.every(value => typeof value === "string")) return null;
  storage.setItem(GROUP_ORDER, legacy);
  return legacy;
}

export async function loadImportedOrder(storage: Pick<Storage, "getItem" | "setItem">): Promise<void> {
  if (migrateBrowserOrder(storage) !== null) return;
  try {
    const response = await fetch("./group-order.json", { cache: "no-store" });
    if (!response.ok) return;
    const order: unknown = await response.json();
    if (Array.isArray(order) && order.every(value => typeof value === "string")) {
      if (storage.getItem(GROUP_ORDER) === null) storage.setItem(GROUP_ORDER, JSON.stringify(order));
    }
  } catch { /* A first install can use the collection order. */ }
}
