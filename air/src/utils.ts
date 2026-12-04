export function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  attrs?: {
    className?: string;
    id?: string;
    text?: string;
    title?: string;
    type?: string;
    placeholder?: string;
    value?: string;
    checked?: boolean;
    disabled?: boolean;
    attrs?: Record<string, string>;
  },
  children?: Array<Node | string | null | undefined>,
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (attrs) {
    if (attrs.className) node.className = attrs.className;
    if (attrs.id) node.id = attrs.id;
    if (attrs.text !== undefined) node.textContent = attrs.text;
    if (attrs.title) node.title = attrs.title;
    if (attrs.type && "type" in node) (node as HTMLInputElement).type = attrs.type;
    if (attrs.placeholder && "placeholder" in node) (node as HTMLInputElement).placeholder = attrs.placeholder;
    if (attrs.value !== undefined && "value" in node) (node as HTMLInputElement).value = attrs.value;
    if (attrs.checked !== undefined && "checked" in node) (node as HTMLInputElement).checked = attrs.checked;
    if (attrs.disabled !== undefined && "disabled" in node) (node as HTMLButtonElement).disabled = attrs.disabled;
    if (attrs.attrs) {
      for (const [k, v] of Object.entries(attrs.attrs)) {
        node.setAttribute(k, v);
      }
    }
  }
  if (children) {
    for (const child of children) {
      if (child === null || child === undefined) continue;
      node.append(typeof child === "string" ? document.createTextNode(child) : child);
    }
  }
  return node;
}

export function clear(node: HTMLElement): void {
  while (node.firstChild) node.removeChild(node.firstChild);
}


export function applySavedOrder(keys: string[], saved: string[]): string[] {
  const remaining = new Set(keys);
  const placed = saved.filter(key => remaining.delete(key));
  return [...placed, ...remaining];
}
