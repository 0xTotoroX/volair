// [INPUT] 原笔记库内的插件设置、快捷键、工作区布局和已启用插件。
// [OUTPUT] Air 设置、快捷键和迁移后的标签标识，保留其它工作区和笔记。
// [POS] 在 Obsidian 退出后由安装命令调用。
// [PROTOCOL] 变更时检查 air/AGENTS.md。
import fs from "node:fs";
import path from "node:path";

export const OLD_PLUGIN = "totoro-dashboard";
export const NEW_PLUGIN = "air-library";
const commandNames = {
  "open-totoro-dashboard": "open-library",
  "toggle-drag-mode": "toggle-drag-mode",
};

function changeLeaves(node) {
  if (node === null || typeof node !== "object") return false;
  if (Array.isArray(node)) return node.map(changeLeaves).some(Boolean);
  if (node.type === "leaf" && node.state?.type === OLD_PLUGIN) {
    node.state.type = NEW_PLUGIN;
    return true;
  }
  return Object.values(node).map(changeLeaves).some(Boolean);
}

export function obsidianMigration(configuration) {
  const changes = new Map();
  const oldData = path.join(configuration, "plugins", OLD_PLUGIN, "data.json");
  const newData = path.join(configuration, "plugins", NEW_PLUGIN, "data.json");
  if (fs.existsSync(oldData) && !fs.existsSync(newData)) {
    const source = fs.readFileSync(oldData);
    const value = JSON.parse(source);
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("旧插件设置格式无效");
    changes.set(newData, source);
  }
  for (const filename of ["workspace.json", "workspaces.json", "workspace-mobile.json"]) {
    const file = path.join(configuration, filename);
    if (!fs.existsSync(file)) continue;
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    if (changeLeaves(value)) changes.set(file, JSON.stringify(value, null, 2) + "\n");
  }
  const hotkeys = path.join(configuration, "hotkeys.json");
  if (fs.existsSync(hotkeys)) {
    const bindings = JSON.parse(fs.readFileSync(hotkeys, "utf8"));
    if (!bindings || typeof bindings !== "object" || Array.isArray(bindings)) {
      throw new Error("Obsidian 快捷键格式无效");
    }
    let changed = false;
    for (const [previous, current] of Object.entries(commandNames)) {
      const previousID = `${OLD_PLUGIN}:${previous}`;
      if (!Object.hasOwn(bindings, previousID)) continue;
      const currentID = `${NEW_PLUGIN}:${current}`;
      if (!Object.hasOwn(bindings, currentID)) bindings[currentID] = bindings[previousID];
      delete bindings[previousID];
      changed = true;
    }
    if (changed) changes.set(hotkeys, JSON.stringify(bindings, null, 2) + "\n");
  }
  const enabled = path.join(configuration, "community-plugins.json");
  if (fs.existsSync(enabled)) {
    const plugins = JSON.parse(fs.readFileSync(enabled, "utf8"));
    if (!Array.isArray(plugins)) throw new Error("Obsidian 插件列表格式无效");
    if (plugins.includes(OLD_PLUGIN)) {
      changes.set(enabled, JSON.stringify([...new Set(plugins.map(id => id === OLD_PLUGIN ? NEW_PLUGIN : id))], null, 2) + "\n");
    }
  }
  return changes;
}
