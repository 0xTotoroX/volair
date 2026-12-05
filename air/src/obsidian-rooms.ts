import { bindRoomOrder } from "./obsidian-room-order";
import { addRoomField } from "./obsidian-room-field";
import { getIcon, TFile, TFolder, type MetadataCache, type TAbstractFile } from "obsidian";

const natural = new Intl.Collator("zh-CN", { numeric: true });
type OpenEntry = (entry: TAbstractFile, newTab: boolean) => void;
const subjects: [RegExp, string][] = [
  [/地图|导航/, "map"], [/草稿|便签|随笔/, "notebook-pen"], [/灵感|想法/, "lightbulb"],
  [/讨论/, "messages-square"], [/工程|开发|code|编程/i, "code-2"], [/求职|简历/, "briefcase-business"], [/VPS/i, "server"],
  [/账|财务|保险/, "wallet"], [/旅行|出行|居住/, "compass"], [/健康|医学/, "heart-pulse"],
  [/课程|教育|留学/, "graduation-cap"], [/书库|读书|阅读/, "book-open"], [/手册|术语/, "book-marked"],
  [/音乐|音频/, "music-2"], [/同步/, "refresh-cw"], [/LoreLab/i, "library-big"],
  [/^AGENTS\.md$/i, "file-code-2"], [/直播|视频/, "video"], [/归档/, "archive"],
];

function entryIcon(entry: TAbstractFile, cache: MetadataCache): SVGElement | null {
  const meta = entry instanceof TFile ? cache.getFileCache(entry) : null;
  const custom = meta?.frontmatter?.icon;
  if (typeof custom === "string") {
    const icon = getIcon(custom.replace(/^lucide[-:]/, ""));
    if (icon) return icon;
  }
  const hints = [entry.name, ...(meta?.tags?.map(tag => tag.tag) ?? []), meta?.headings?.[0]?.heading];
  for (const hint of hints) {
    if (!hint) continue;
    const match = subjects.find(([pattern]) => pattern.test(hint));
    if (match) return getIcon(match[1]);
  }
  if (entry instanceof TFolder) return getIcon("folder");
  const types: Record<string, string> = { md: "file-text", base: "table-2", canvas: "layout-dashboard",
    pdf: "file-text", png: "image", jpg: "image", mp3: "music", mp4: "video" };
  return getIcon(entry instanceof TFile ? types[entry.extension] ?? "file" : "file");
}

function previews(folder: TFolder): TAbstractFile[] {
  function rank(entry: TAbstractFile): number {
    if (/^(知识地图|🗒️?\s*草稿|灵感乍现)(\.md)?$/.test(entry.name)) return 0;
    if (/^(归档|系统文件夹|未命名)/.test(entry.name)) return 3;
    return entry instanceof TFolder ? 1 : 2;
  }
  const entries = [...folder.children].sort((a, b) => rank(a) - rank(b) || natural.compare(a.name, b.name));
  const shown: TAbstractFile[] = [];
  const seen = new Set<string>();
  for (const entry of entries) {
    const topic = subjects.find(([pattern]) => pattern.test(entry.name))?.[1];
    if (!topic || seen.has(topic) || rank(entry) === 3) continue;
    shown.push(entry);
    seen.add(topic);
    if (shown.length === 3) return shown;
  }
  return shown.concat(entries.filter(entry => !shown.includes(entry)).slice(0, 3 - shown.length));
}

function svg<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string>): SVGElementTagNameMap[K] {
  const el = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [name, value] of Object.entries(attrs)) el.setAttribute(name, value);
  return el;
}

function structure(): SVGSVGElement {
  const house = svg("svg", { viewBox: "0 0 360 208", "aria-hidden": "true", class: "air-section" });
  const faces = [
    ["left", "M12 136V82l92-72v54Z"],
    ["back", "M104 10 348 61v54L104 64Z"],
    ["floor", "M12 136 104 64l244 51-92 72Z"],
    ["rim", "M12 136l244 51 92-72"],
  ];
  for (const [part, d] of faces) house.append(svg("path", { d, class: "air-face-" + part }));
  return house;
}

export function renderRooms(main: HTMLElement, folders: TFolder[], cache: MetadataCache,
  label: (entry: TAbstractFile) => string, open: OpenEntry, swap: (from: string, to: string) => Promise<void>): void {
  main.addClass("air-atlas");
  addRoomField(main);
  const map = main.createDiv({ cls: "air-map" });
  for (const folder of folders) {
    const name = label(folder);
    const room = map.createEl("section", { cls: "air-room", attr: { "aria-label": name, "data-path": folder.path } });
    const door = room.createEl("button", { cls: "air-room-open", attr: { "aria-label": "进入" + name } });
    door.append(structure());
    const sign = door.createSpan({ cls: "air-room-sign" });
    sign.createSpan({ text: name });
    const arrow = getIcon("arrow-up-right");
    if (arrow) sign.append(arrow);
    door.onclick = () => open(folder, false);

    door.draggable = folders.length > 1;

    const items = previews(folder);
    items.forEach((entry, index) => {
      const spot = items.length === 1 ? 1 : index;
      const button = room.createEl("button", { cls: "air-exhibit", attr: {
        "data-path": entry.path, "aria-label": label(entry), title: label(entry),
      } });
      button.draggable = entry instanceof TFolder || (entry instanceof TFile && entry.extension === "md");
      button.style.setProperty("--spot", String(spot));
      const icon = entryIcon(entry, cache) ?? getIcon(entry instanceof TFolder ? "folder" : "file");
      if (icon) button.createSpan({ cls: "air-object" }).append(icon);
      // The pictogram already identifies the entry. Keep its full filename in the tooltip.
      const caption = label(entry).replace(/^\p{Extended_Pictographic}\uFE0F?\s+/u, "");
      button.createSpan({ cls: "air-exhibit-name", text: caption || label(entry) });
      button.onclick = event => open(entry, event.metaKey || event.ctrlKey);
    });
  }
  if (folders.length > 1) bindRoomOrder(map, swap);
}
