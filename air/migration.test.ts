import { expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { migrateBrowserOrder, GROUP_ORDER } from "./src/browser-migration";
import { obsidianMigration } from "./migration/obsidian.mjs";
import { readSites } from "./src/site-bookmarks";
import { groupKeys } from "./src/group-order";
import { applySavedOrder } from "./src/utils";

test("browser upgrade retains manual order and fresh data replaces the default list", () => {
  const input = readSites({ lists: [
    { title: "Work", items: [{ name: "Docs", url: "https://example.org/docs" }] },
    { title: "Home", items: [{ name: "Notes", url: "https://example.org/notes" }] },
  ] });
  const keys = groupKeys(input.lists);
  const map = new Map([["chibi.group-order.v1", JSON.stringify([...keys].reverse())]]);
  const storage = { getItem: (key: string) => map.get(key) ?? null,
    setItem: (key: string, value: string) => { map.set(key, value); } };
  expect(applySavedOrder(keys, JSON.parse(migrateBrowserOrder(storage)!))).toEqual([...keys].reverse());
  map.set(GROUP_ORDER, JSON.stringify(keys));
  expect(JSON.parse(migrateBrowserOrder(storage)!)).toEqual(keys);
  expect(input.lists.flatMap(group => group.items).map(site => site.url)).toEqual([
    "https://example.org/docs", "https://example.org/notes",
  ]);
});

test("Obsidian migration restores settings, shortcuts and open tabs once, with other plugins intact", () => {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "air-obsidian-test-"));
  try {
    const old = path.join(scratch, "plugins/totoro-dashboard");
    const next = path.join(scratch, "plugins/air-library");
    fs.mkdirSync(old, { recursive: true });
    fs.mkdirSync(next, { recursive: true });
    fs.writeFileSync(path.join(old, "data.json"), JSON.stringify({ roomOrder: ["B", "A"], unrelated: true }));
    fs.writeFileSync(path.join(scratch, "community-plugins.json"), JSON.stringify(["calendar", "totoro-dashboard"]));
    const hotkeys = path.join(scratch, "hotkeys.json");
    const open = [{ modifiers: ["Alt", "Shift"], key: "L" }];
    const calendar = [{ modifiers: ["Mod", "Shift"], key: "C" }];
    fs.writeFileSync(hotkeys, JSON.stringify({
      "totoro-dashboard:open-totoro-dashboard": open,
      "totoro-dashboard:toggle-drag-mode": [{ modifiers: ["Alt"], key: "D" }],
      "air-library:toggle-drag-mode": [],
      "calendar:open": calendar,
    }));
    const existing = { main: { children: [
      { type: "leaf", state: { type: "totoro-dashboard", state: { folder: "B" } } },
      { type: "leaf", state: { type: "markdown", state: { file: "totoro-dashboard" } } },
    ] } };
    fs.writeFileSync(path.join(scratch, "workspace.json"), JSON.stringify(existing));
    const changes = obsidianMigration(scratch);
    expect(changes.size).toBe(4);
    for (const [file, contents] of changes) fs.writeFileSync(file, contents);
    expect(JSON.parse(fs.readFileSync(path.join(next, "data.json"), "utf8")).roomOrder).toEqual(["B", "A"]);
    expect(JSON.parse(fs.readFileSync(path.join(scratch, "community-plugins.json"), "utf8"))).toEqual(["calendar", "air-library"]);
    expect(JSON.parse(fs.readFileSync(hotkeys, "utf8"))).toEqual({
      "air-library:open-library": open,
      "air-library:toggle-drag-mode": [],
      "calendar:open": calendar,
    });
    const workspace = JSON.parse(fs.readFileSync(path.join(scratch, "workspace.json"), "utf8"));
    expect(workspace.main.children[0].state).toEqual({ type: "air-library", state: { folder: "B" } });
    expect(workspace.main.children[1]).toEqual(existing.main.children[1]);
    expect(obsidianMigration(scratch).size).toBe(0);
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
});
