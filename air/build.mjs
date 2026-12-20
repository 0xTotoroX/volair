// [INPUT] Air 源码、静态素材、公开默认站点与 Bun。
// [OUTPUT] 可独立安装的 Chromium 或 Obsidian 插件。
// [POS] 只构建指定宿主，普通构建不写用户目录。
// [PROTOCOL] 变更时检查 air/AGENTS.md。
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { iris } from "./src/accent.mjs";
import { browserManifest, browserScripts, browserStatic, featureIDs, icons, retiredFiles } from "./browser-package.mjs";

const root = import.meta.dirname;
const targets = {
  browser: {
    scripts: browserScripts,
    files: { ...browserStatic, "default-bookmarks.json": "bookmarks.json" },
    assets: Object.values(icons),
    manifest: browserManifest,
  },
  obsidian: {
    scripts: { "main.js": "obsidian-plugin.ts" },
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
for (const [file, entry] of Object.entries(target.scripts)) {
  const options = target.options ?? [
    "--target=browser", file === "newtab.js" ? "--format=esm" : "--format=iife",
    "--define", "AIR_INCLUDED=" + JSON.stringify(featureIDs),
  ];
  execFileSync(process.env.AIR_BUN || "bun", [
    "build", path.join(root, "src", entry), "--outfile", path.join(output, file), ...options, "--minify",
  ], { stdio: "inherit" });
}
for (const [source, destination] of Object.entries(target.files)) {
  const input = path.join(root, "src", source);
  if (name === "browser" && destination.endsWith(".css")) {
    const {palette, switchStyle} = await import("./src/browser/ui/theme.mjs");
    const controls = destination === "tools.css" ? switchStyle : "";
    fs.writeFileSync(path.join(output, destination),
      `:root {${palette}}\n${controls}${fs.readFileSync(input, "utf8")}`);
  } else fs.copyFileSync(input, path.join(output, destination));
}
if (name === "obsidian") {
  const sheet = path.join(output, "styles.css");
  const tones = Object.entries(iris).map(([mode, tone]) =>
    `body.theme-${mode} { --air-ink-accent: ${tone.text}; --air-fill-accent: ${tone.fill}; --air-selected: ${tone.selected}; }`
  ).join("\n");
  fs.writeFileSync(sheet, tones + "\n" + fs.readFileSync(sheet, "utf8"));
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
if (name === "browser") {
  for (const script of retiredFiles) fs.rmSync(path.join(output, script), { force: true });
}
fs.writeFileSync(path.join(output, "manifest.json"), JSON.stringify(target.manifest, null, 2) + "\n");
console.log(output);
