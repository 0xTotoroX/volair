// [INPUT] 功能注册表和运行状态。
// [OUTPUT] Obsidian 设置中的 Air 页面。
// [POS] 仅处理交互，持久化与启停交由功能管理器。
// [PROTOCOL] 常用设置每项只占一行。补充说明供悬停和辅助阅读，敏感操作在配置页说明。
import { Notice, PluginSettingTab, Setting, type Plugin } from "obsidian";
import { settingIcon } from "./design";
import type { Features } from "./features";

export class AirSettings extends PluginSettingTab {
  constructor(host: Plugin, private readonly features: Features) {
    super(host.app, host);
  }

  display(): void {
    const root = this.containerEl;
    root.empty();
    root.addClass("air-settings");
    const groups = new Set(this.features.items.map(item => item.group));
    for (const group of groups) {
      new Setting(root).setName(group).setHeading();
      for (const feature of this.features.items.filter(item => item.group === group)) {
        const row = new Setting(root).setName(feature.label);
        row.settingEl.dataset.airFeature = feature.id;
        if (feature.description) row.nameEl.title = feature.description;
        settingIcon(row.settingEl, feature.icon);
        if (feature.configure) {
          row.addExtraButton(button => button.setIcon("settings-2")
            .setTooltip("配置" + feature.label).onClick(() => feature.configure?.()));
        }
        row.addToggle(toggle => {
          toggle.toggleEl.setAttribute("aria-label", feature.label);
          if (feature.description) toggle.toggleEl.setAttribute("aria-description", feature.description);
          toggle.setValue(this.features.enabled(feature)).onChange(async value => {
            toggle.setDisabled(true);
            try {
              await this.features.set(feature, value);
            } catch (error) {
              console.warn("Air 设置失败", feature.id, error);
              new Notice("「" + feature.label + "」修改失败，已保留原设置。");
            } finally {
              toggle.setValue(this.features.enabled(feature)).setDisabled(false);
            }
          });
        });
      }
    }
  }
}
