// [INPUT] 宿主主题、图标名和操作说明。
// [OUTPUT] Air 设置与网页共用的线性图标和可访问按钮。
// [POS] 视觉基础控件。颜色、尺寸和动效见 obsidian.css。
// [PROTOCOL] 检查明暗外观、窄面板和减少动态效果。
import { setIcon } from "obsidian";

export function iconButton(parent: HTMLElement, icon: string, label: string,
  run: () => void): HTMLButtonElement {
  const button = parent.createEl("button", {
    cls: "clickable-icon air-icon-button", attr: { "aria-label": label, type: "button" },
  });
  setIcon(button, icon);
  button.onclick = run;
  return button;
}

export function settingIcon(parent: HTMLElement, name: string): void {
  const icon = parent.createSpan({ cls: "air-setting-icon", attr: { "aria-hidden": "true" } });
  setIcon(icon, name);
  parent.prepend(icon);
}
