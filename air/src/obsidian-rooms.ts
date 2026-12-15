// [INPUT] 文件夹与笔记预览、房间投影及首页动效开关。
// [OUTPUT] 固定的按钮热区与可独立移动的模型、门牌和图标。
// [POS] 首页房间视图。目录导航、拖放和动效的生命周期分别管理。
// [PROTOCOL] 修改模型时核对点击、拖放、键盘操作及降低动态效果。
import { bindRoomOrder } from "./obsidian-room-order";
import { addRoomField, type RoomScene } from "./obsidian-room-field";
import { projectRoom, rest, type Point } from "./obsidian-room-model";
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

const initial = projectRoom(rest);
const faceNames = Object.keys(initial.faces) as (keyof typeof initial.faces)[];
const polygon = (points: Point[]) => points.map(p => p.x.toFixed(2) + "," + p.y.toFixed(2)).join(" ");

function structure(room: HTMLElement, door: HTMLElement, sign: HTMLElement): RoomScene {
  const house = svg("svg", { viewBox: "0 0 360 208", "aria-hidden": "true", class: "air-section" });
  const faces = faceNames.map(part => {
    const face = svg("polygon", { class: "air-face-" + part });
    house.append(face);
    return face;
  });
  door.prepend(house);
  const exhibits = [...room.querySelectorAll<HTMLElement>(".air-exhibit")].map(button => {
    const id = Number(button.dataset.spot), origin = initial.spots[id];
    button.style.left = origin.x / 3.6 + "%";
    button.style.top = (origin.y - 4) / 2.08 + "%";
    return { id, origin, button };
  });
  const draw: RoomScene["draw"] = pose => {
    const projection = pose === rest ? initial : projectRoom(pose);
    const { sign: position, slope, spots } = projection;
    faces.forEach((face, i) => face.setAttribute("points", polygon(projection.faces[faceNames[i]])));
    sign.style.transform = "translate(" + position.x / 3.6 + "cqw, " + position.y / 3.6 +
      "cqw) matrix(1," + slope + ",0,1,0,0) translateY(-50%)";
    for (const { id, origin, button } of exhibits) {
      const dx = (spots[id].x - origin.x) / 3.6, dy = (spots[id].y - origin.y) / 3.6;
      button.style.setProperty("--air-shift", dx.toFixed(3) + "cqw " + dy.toFixed(3) + "cqw");
    }
    room.style.setProperty("--air-light", (pose.lift * 5 + pose.x * 2).toFixed(2) + "%");
  };
  draw(rest);
  return { room, draw };
}

export function renderRooms(main: HTMLElement, folders: TFolder[], cache: MetadataCache,
  label: (entry: TAbstractFile) => string, open: OpenEntry, swap: (from: string, to: string) => Promise<void>, motion = true): (() => void) | undefined {
  main.addClass("air-atlas");
  const scenes: RoomScene[] = [];
  const map = main.createDiv({ cls: "air-map" });
  for (const folder of folders) {
    const name = label(folder);
    const room = map.createEl("section", { cls: "air-room", attr: { "aria-label": name, "data-path": folder.path } });
    const door = room.createEl("button", { cls: "air-room-open", attr: { "aria-label": "进入" + name } });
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
      button.dataset.spot = String(spot);
      const icon = entryIcon(entry, cache) ?? getIcon(entry instanceof TFolder ? "folder" : "file");
      if (icon) button.createSpan({ cls: "air-object" }).append(icon);
      // The pictogram already identifies the entry. Keep its full filename in the tooltip.
      const caption = label(entry).replace(/^\p{Extended_Pictographic}\uFE0F?\s+/u, "");
      button.createSpan({ cls: "air-exhibit-name", text: caption || label(entry) });
      button.onclick = event => open(entry, event.metaKey || event.ctrlKey);
    });
    scenes.push(structure(room, door, sign));
  }
  if (folders.length > 1) bindRoomOrder(map, swap);
  if (motion) return addRoomField(main, scenes);
}
