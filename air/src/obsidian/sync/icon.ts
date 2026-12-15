// [INPUT] Air 插件生命周期和 Obsidian 图标接口。
// [OUTPUT] Git 设置、同步窗口、状态栏及提醒共用的圆角菱形分支。
// [POS] 在功能注册时登记一次，关闭自动同步后设置页仍可使用。
// [PROTOCOL] 只注册 Air 私有名称，颜色跟随宿主，插件卸载时释放。
import { addIcon, removeIcon, setIcon, type Plugin } from "obsidian";

export const GIT_ICON = "air-library-git-sync";

export function registerGitIcon(host: Plugin) {
  addIcon(GIT_ICON, `<g>
    <g fill="none" stroke="currentColor" stroke-width="8" stroke-linejoin="round" stroke-linecap="round">
      <path d="M41 10 Q50 1 59 10 L90 41 Q99 50 90 59 L59 90 Q50 99 41 90 L10 59 Q1 50 10 41 Z"/>
      <path d="M31 20 46 35 V67 M46 35 Q50 50 68 50"/>
    </g>
    <g fill="currentColor" stroke="none">
      <circle cx="46" cy="35" r="8.5"/>
      <circle cx="46" cy="67" r="8.5"/>
      <circle cx="68" cy="50" r="8.5"/>
    </g>
  </g>`);
  host.register(() => removeIcon(GIT_ICON));
}

export function gitIcon(parent: HTMLElement) {
  const icon = parent.createSpan({ cls: "air-git-icon", attr: { "aria-hidden": "true" } });
  setIcon(icon, GIT_ICON);
  return icon;
}
