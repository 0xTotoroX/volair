// [INPUT] Air 源码、静态素材、公开默认站点与 Bun。
// [OUTPUT] 可独立安装的 Chromium 或 Obsidian 插件。
// [POS] 只构建指定宿主，普通构建不写用户目录。
// [PROTOCOL] 变更时检查 air/AGENTS.md。
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const root = import.meta.dirname;
const icons = Object.fromEntries([16, 32, 48, 128].map(size => [size, `icons/${size}.png`]));
const targets = {
  browser: {
    entry: "ext-entry.ts",
    output: "newtab.js",
    options: ["--target=browser", "--format=esm"],
    files: { "newtab.html": "newtab.html", "launcher.css": "air.css", "default-bookmarks.json": "bookmarks.json" },
    assets: Object.values(icons),
    manifest: {
      manifest_version: 3,
      name: "Air",
      version: "1.0.0",
      description: "按分组查找常用网站，一键打开。",
      icons,
      chrome_url_overrides: { newtab: "newtab.html" },
      permissions: ["favicon"],
    },
  },
  obsidian: {
    entry: "obsidian-plugin.ts",
    output: "main.js",
    options: ["--target=node", "--format=cjs", "--external=obsidian", "--external=electron", "--external=@electron/remote", "--external=@codemirror/view", "--external=@codemirror/state"],
    files: { "obsidian.css": "styles.css" },
    manifest: {
      id: "air-library", name: "Air", version: "1.8.0", minAppVersion: "1.13.0",
      description: "笔记库首页、网页入口、拖放、快捷操作、图片缩放、选区工具栏、代码预览、粘贴清理与笔记排版。",
      author: "Totoro", isDesktopOnly: true,
    },
  },
};

const [name, ...extra] = process.argv.slice(2);
if (!Object.hasOwn(targets, name) || extra.length) throw new Error("用法：node air/build.mjs <browser|obsidian>");
const target = targets[name];
const output = path.join(root, "build", name);
fs.mkdirSync(output, { recursive: true });
execFileSync(process.env.AIR_BUN || "bun", [
  "build", path.join(root, "src", target.entry), "--outfile", path.join(output, target.output), ...target.options, "--minify",
], { stdio: "inherit" });
for (const [source, destination] of Object.entries(target.files)) {
  fs.copyFileSync(path.join(root, "src", source), path.join(output, destination));
}
if (name === "obsidian") {
  for (const feature of ["navigation", "images", "sync"]) {
    const css = fs.readFileSync(path.join(root, "src/obsidian", feature, "style.css"), "utf8");
    fs.appendFileSync(path.join(output, "styles.css"), "\n" + css + "\n");
  }
}
for (const asset of target.assets ?? []) {
  const destination = path.join(output, asset);
  fs.mkdirSync(path.dirname(destination), { recursive: true });
  fs.copyFileSync(path.join(root, "assets", asset), destination);
}
fs.writeFileSync(path.join(output, "manifest.json"), JSON.stringify(target.manifest, null, 2) + "\n");
console.log(output);
