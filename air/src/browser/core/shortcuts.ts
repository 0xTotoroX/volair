// [INPUT] 独立数字键盘或用户录入的 KeyboardEvent.code。
// [OUTPUT] 仅调速的三个命令，供设置录入和网页分发共用。
// [POS] 保留 Volair 遥控器输出，不区分实体键盘和遥控器。
// [PROTOCOL] 键位改变时同步快捷键测试及 air/README.md。
export const speedPresets = [1,1.25,1.5,1.75,2,3];
export const speedKeys = { increase: "Numpad8", decrease: "Numpad2", reset: "Numpad5" };
export type SpeedCommand = keyof typeof speedKeys;
export const actions = Object.keys(speedKeys) as SpeedCommand[];
const allowed = /^(?:(?:Alt|Control|Meta|Shift)\+)*(?:Numpad(?:[0-9]|Add|Subtract|Multiply|Divide|Decimal)|F(?:[1-9]|1[0-9]|20)|Key[A-Z]|Digit[0-9]|BracketLeft|BracketRight|Equal|Minus|Comma|Period|Slash|Semicolon|Backslash|Backquote|Quote)$/;

export function validKeys(value: unknown): value is typeof speedKeys {
  if (!value || typeof value !== "object") return false;
  const keys = actions.map(action => (value as typeof speedKeys)[action]);
  return keys.every(key => typeof key === "string" && allowed.test(key)) && new Set(keys).size === keys.length;
}

export function combo(event: KeyboardEvent): string {
  return [event.altKey && "Alt", event.ctrlKey && "Control", event.metaKey && "Meta",
    event.shiftKey && "Shift", event.code].filter(Boolean).join("+");
}

export function speedCommand(keys: typeof speedKeys, e: KeyboardEvent, inPanel = false): SpeedCommand | undefined {
  if (e.defaultPrevented || e.isComposing || e.keyCode === 229 || e.getModifierState("AltGraph")) return;
  const key = combo(e);
  const action = actions.find(action => keys[action] === key);
  if (!action || document.designMode === "on") return;
  // 输入区可能位于 Shadow DOM，不能只检查事件在 document 上的 target。
  for (const element of e.composedPath()) {
    if (inPanel && element instanceof HTMLInputElement && element.type === "range") continue;
    if (element instanceof HTMLElement && (element.isContentEditable ||
        element.matches('input, textarea, select, [role="textbox"], [role="combobox"], [role="spinbutton"], [role="searchbox"]'))) return;
  }
  return action;
}
