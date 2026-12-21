// [INPUT] Air 构建目录、目标安装目录、可选的旧收藏导出和 ego 分组只读核对。
// [OUTPUT] 目标宿主的插件文件。升级保留个人收藏、排序、设置和工作区。
// [POS] 安装入口。需要改写工作区的 Obsidian 升级在宿主退出后执行。
// [PROTOCOL] 变更时检查 air/AGENTS.md。
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { browserFiles, retiredFiles } from "./browser-package.mjs";
import { prepareGroupCheck, executable as groupChecker } from "./native-groups/install.mjs";
import { NEW_PLUGIN, obsidianMigration } from "./migration/obsidian.mjs";

const root = import.meta.dirname;
const [target, directory, ...args] = process.argv.slice(2);
const refreshBrowser = args.includes("--upgrade");
const egoIndex = args.indexOf("--ego-profile");
const egoProfile = egoIndex < 0 ? undefined : args[egoIndex + 1];
const removeCheck = args.includes("--remove-group-check");
const snapshotIndex = args.indexOf("--snapshot");
const snapshotPath = snapshotIndex < 0 ? undefined : args[snapshotIndex + 1];
if (!["browser", "obsidian"].includes(target) || !directory
    || (target === "obsidian" && args.length)
    || (snapshotIndex >= 0 && !snapshotPath)
    || (egoIndex >= 0 && (!refreshBrowser || !egoProfile || snapshotPath))
    || (removeCheck && !egoProfile)
    || args.length !== Number(refreshBrowser) + (snapshotPath ? 2 : 0) + (egoProfile ? 2 : 0) + Number(removeCheck)) {
  throw new Error(
    "用法：node air/install.mjs browser <扩展目录> [--upgrade] [--snapshot <Air 导出.json>] [--ego-profile <配置名> [--remove-group-check]]\n"
    + "      node air/install.mjs obsidian <笔记库的 .obsidian 目录>",
  );
}

function readJSON(file) {
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

function checkCollection(books) {
  if (!Array.isArray(books?.lists) || !books.lists.every(group =>
    typeof group?.title === "string" && Array.isArray(group?.items) && group.items.every(site => {
      if (typeof site?.name !== "string" || !site.name.trim() || typeof site.url !== "string") return false;
      const url = URL.parse(site.url);
      return url && ["https:", "http:"].includes(url.protocol);
    }))) throw new Error("收藏包含无法迁移的条目，原文件已保留");
}

function installBrowser(source, destination) {
  const changes = packageFiles(source, destination, browserFiles);
  const collection = path.join(destination, "bookmarks.json");
  const existing = fs.existsSync(collection);
  const manifest = path.join(destination, "manifest.json");
  const installed = fs.existsSync(manifest) ? readJSON(manifest) : null;
  if (installed && installed.name !== "Air" && !refreshBrowser) {
    throw new Error("升级旧扩展需要 --upgrade，或在新目录安装");
  }
  if (installed?.name === "Air" && installed.background?.service_worker === "background.js"
      && (installed.action?.default_popup === "popup.html" ||
          (installed.commands?._execute_action && installed.options_ui?.page === "options.html"))) {
    for (const name of retiredFiles) {
      const file = path.join(destination, name);
      if (fs.lstatSync(file, { throwIfNoEntry:false })?.isFile()) changes.set(file, null);
    }
  }
  if (existing) checkCollection(readJSON(collection));
  if (snapshotPath) {
    const snapshot = readJSON(snapshotPath);
    checkCollection(snapshot);
    if (!Array.isArray(snapshot.groupOrder) || !snapshot.groupOrder.every(item => typeof item === "string")) {
      throw new Error("导出文件缺少分组顺序");
    }
    if (existing && JSON.stringify(readJSON(collection).lists) !== JSON.stringify(snapshot.lists)) {
      throw new Error("目的地已有不同收藏，请在新目录导入或先备份");
    }
    if (!existing) changes.set(collection, JSON.stringify({ lists: snapshot.lists }, null, 2) + "\n");
    const order = path.join(destination, "group-order.json");
    if (!fs.existsSync(order)) changes.set(order, JSON.stringify(snapshot.groupOrder) + "\n");
  } else if (!existing) {
    if (refreshBrowser && installed?.name !== "Air") throw new Error("请先导出旧收藏，再用 --snapshot 导入");
    changes.set(collection, fs.readFileSync(path.join(source, "bookmarks.json")));
  }
  // A managed unpacked extension keeps its origin when upgraded in the same directory.
  if (installed?.key) {
    const nextManifest = JSON.parse(changes.get(manifest));
    nextManifest.key = installed.key;
    changes.set(manifest, JSON.stringify(nextManifest, null, 2) + "\n");
  }
  prepareGroupCheck(changes,destination,installed,egoProfile,removeCheck);
  return changes;
}

function packageFiles(source, destination, files) {
  return new Map(files.map(name => [path.join(destination, name), fs.readFileSync(path.join(source, name))]));
}

function write(file, contents, mode = 0o600) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const temporary = path.join(path.dirname(file), `.air-${randomUUID()}.tmp`);
  try {
    fs.writeFileSync(temporary, contents, { flag: "wx", mode });
    fs.renameSync(temporary, file);
  } finally {
    fs.rmSync(temporary, { force: true });
  }
}

function apply(changes, destination) {
  // Save originals outside the extension or vault. Each replacement is atomic.
  const backups = fs.mkdtempSync(path.join(os.tmpdir(), "air-upgrade-"));
  const originals = [];
  try {
    for (const file of changes.keys()) {
      if (!fs.existsSync(file)) { originals.push([file, null]); continue; }
      const previous = path.join(backups, String(originals.length));
      fs.copyFileSync(file, previous);
      fs.chmodSync(previous, 0o600);
      originals.push([file, previous, fs.statSync(file).mode & 0o777]);
    }
    fs.writeFileSync(path.join(backups, "files.json"), JSON.stringify(originals, null, 2), { mode: 0o600 });
    let written = 0;
    try {
      for (const [file, contents] of changes) {
        if (contents === null) fs.unlinkSync(file);
        else write(file, contents, file === groupChecker ? 0o700 : originals[written][2]);
        written++;
      }
    } catch (error) {
      for (const [file, previous, mode] of originals.slice(0, written).reverse()) {
        if (previous) write(file, fs.readFileSync(previous), mode);
        else fs.unlinkSync(file);
      }
      throw error;
    }
  } catch (error) {
    console.error(`恢复资料保存在 ${backups}`);
    throw error;
  }
  if (originals.some(([, previous]) => previous)) console.log(`升级前副本 ${backups}`);
  console.log(destination);
}

const destination = path.resolve(directory);
const source = path.join(root, "build", target);
if (target === "browser") {
  apply(installBrowser(source, destination), destination);
} else {
  const processes = spawnSync("/usr/bin/pgrep", ["-x", "Obsidian"]);
  if (processes.status !== 1) throw new Error("请退出 Obsidian 后再安装或迁移，以免覆盖工作区");
  if (!fs.statSync(destination).isDirectory() || !fs.existsSync(path.join(destination, "app.json"))) {
    throw new Error("请选择已初始化笔记库的配置目录");
  }
  const installed = path.join(destination, "plugins", NEW_PLUGIN);
  const changes = packageFiles(source, installed, ["manifest.json", "main.js", "styles.css"]);
  for (const [file, contents] of obsidianMigration(destination)) changes.set(file, contents);
  apply(changes, installed);
}
