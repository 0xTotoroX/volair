// [INPUT] 浏览器宿主和独立功能的入口、图标尺寸与静态资源。
// [OUTPUT] 构建和安装共用的文件清单，不覆盖用户的收藏和顺序。
// [POS] 业务模块从目录发现，只有按钮和命令描述随宿主加载。
// [PROTOCOL] 增减浏览器产物时同步 air/AGENTS.md 与升级测试。
import fs from "node:fs";
import path from "node:path";

export const icons = Object.fromEntries([16, 32, 48, 128].map(size => [size, "icons/" + size + ".png"]));
const modules = ["reader", "outline", "speed", "pip", "image-preview"];
export const featureIDs = modules.filter(id =>
  fs.existsSync(path.join(import.meta.dirname, "src/browser/features", id, "index.ts")));
export const browserScripts = {
  "newtab.js": "ext-entry.ts",
  "popup.js": "browser/popup/index.ts",
  "options.js": "browser/options/index.ts",
  "background.js": "browser/background.ts",
  ...Object.fromEntries(featureIDs.map(id => [id + ".js", "browser/entries/" + id + ".ts"])),
  ...(featureIDs.some(id => id === "speed" || id === "pip") ? { "video.js": "browser/entries/video.ts" } : {}),
  ...(featureIDs.includes("speed") ? { "keys.js": "browser/entries/keys.ts" } : {}),
  ...(featureIDs.includes("image-preview") ? { "hover.js": "browser/entries/hover.ts" } : {}),
};
export const browserStatic = {
  "newtab.html": "newtab.html", "launcher.css": "air.css",
  "browser/options/index.html": "options.html",
  "browser/ui/tools.css": "tools.css",
};
export const browserFiles = [
  ...Object.keys(browserScripts), ...Object.values(browserStatic), ...Object.values(icons), "manifest.json",
];

// 仅允许清理由本构建器负责的已退役文件，绝不根据目标目录内容猜测。
export const retiredFiles = [...modules.map(id => id + ".js"), "keys.js", "hover.js", "video.js",
  "popup.html", "edge.js", "trial.html", "trial.css", "trial.js", "coast.webm"]
  .filter(name => !Object.hasOwn(browserScripts, name));

// 浏览器最多预分配四组按键。图片预览仍可通过扩展快捷键页单独绑定。
const shortcuts = {_execute_action: ["打开 Air","A"], reader: ["切换阅读模式","R"], outline: ["切换网页大纲","O"],
  pip: ["切换画中画","P"], "image-preview": ["切换图片预览",""]};
export const browserManifest = {
  manifest_version: 3, name: "Air", version: "1.0.0",
  version_name: "1.1.0 开发版",
  description: "在新标签页查找打开的网页、整理任务和收藏，按需开启阅读、大纲、视频及图片工具。",
  icons,
  chrome_url_overrides: { newtab: "newtab.html" },
  action: { default_title: "Air · 网页工具", default_icon: icons },
  options_ui: { page: "options.html", open_in_tab: true },
  background: { service_worker: "background.js" },
  commands: Object.fromEntries(Object.entries(shortcuts).filter(([id]) => id === "_execute_action" || featureIDs.includes(id))
    .map(([id, [description,key]]) => [id, {
      ...(id === "_execute_action" ? {} : {description}),
      ...(key ? {suggested_key:{default:"Alt+Shift+"+key, mac:"MacCtrl+Shift+"+key}} : {}),
    }])),
  permissions: ["favicon", "activeTab", "scripting", "storage"],
  optional_permissions: ["tabs", "tabGroups", "alarms"],
  optional_host_permissions: ["https://*/*", "http://*/*"],
};
