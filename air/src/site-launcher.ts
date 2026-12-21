// [INPUT]: 初始清单、本机收藏、可选标签页及窗口间的存储变化。
// [OUTPUT]: 首页浏览、搜索、编辑和同窗口复用，按当前清单核对写入。
// [POS]: 浏览器新标签页的视图协调。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";
import { el } from "./utils";
import { GROUP_ORDER } from "./browser-migration";
import { COLLECTION, defaultBookmarks, isCurrent, readCollection, saveCollection, type Collection } from "./site-bookmarks";
import { siteGroups } from "./site-layout";
import { createSiteEditor } from "./site-editor";
import { createSiteSearch } from "./site-search";
import { mountSiteField } from "./site-field";
import { enableReuse } from "./browser/tabs/controller";

// Reverse a single-tone mark only when its ink matches the background.
// A site can supply different favicons for different pages on the same host.
const iconInks = new Map<string, string>();
let iconSampler: CanvasRenderingContext2D | null = null;

function iconInk(img: HTMLImageElement): string {
  const cached = iconInks.get(img.src);
  if (cached !== undefined) return cached;
  const size = 20;
  if (!iconSampler) {
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = size;
    iconSampler = canvas.getContext("2d", { willReadFrequently: true });
  }
  if (!iconSampler) return "";
  iconSampler.clearRect(0, 0, size, size);
  iconSampler.drawImage(img, 0, 0, size, size);
  const pixels = iconSampler.getImageData(0, 0, size, size).data;
  let ink = "";
  for (let i = 0; i < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    const low = Math.min(pixels[i], pixels[i + 1], pixels[i + 2]);
    const high = Math.max(pixels[i], pixels[i + 1], pixels[i + 2]);
    const tone = high < 80 ? "dark" : low > 192 ? "light" : "";
    if (high - low > 12 || !tone || (ink && ink !== tone)) {
      ink = "";
      break;
    }
    ink = tone;
  }
  iconInks.set(img.src, ink);
  return ink;
}

function siteMark(name: string, url: string, featured = false) {
  const mark = el("span", { className: "site-mark", attrs: { "aria-hidden": "true" } });
  const favicon = new URL("./_favicon/", location.href);
  favicon.search = new URLSearchParams({ pageUrl: url, size: featured ? "64" : "32" }).toString();
  const img = el("img", { attrs: { alt: "", width: "20", height: "20" } });
  img.addEventListener("load", () => { img.dataset.ink = iconInk(img); }, { once: true });
  img.addEventListener("error", () => img.remove(), { once: true });
  mark.append(el("span", { text: Array.from(name)[0] }), img);
  img.draggable = false;
  img.src = favicon.href;
  return mark;
}

function searchLink(name: string, url: string): HTMLLIElement {
  const mark = siteMark(name, url);
  const label = el("span", { className: "site-name", text: name });
  return el("li", {}, [el("a", { className: "site", attrs: { href: url } }, [mark, label])]);
}

export function mountLauncher(root: HTMLElement, seed: BookmarkBundle | null) {
  let current: Collection | null = null;
  const directory = el("nav", { id: "sites", className: "site-grid", attrs: { "aria-label": "网站收藏" } });
  const status = el("p", { className: "status", attrs: { role: "status" } });
  const edit = el("button", { className: "search-toggle edit-toggle", type: "button", title: "编辑收藏", attrs: {
    "aria-label": "编辑收藏",
  } });
  const search = createSiteSearch(searchLink, siteMark, open => {
    directory.hidden = edit.hidden = open;
    refreshField();
  });
  const editor = createSiteEditor(siteMark, draft => saveCollection(current!, draft), () => {
    const scroll = window.scrollY;
    setEditing(false);
    reload();
    edit.focus({ preventScroll: true });
    window.scrollTo(0, scroll);
  });
  const actions = el("div", { className: "browse-actions" }, [search.toggle, edit]);
  const header = el("header", {}, [
    el("h1", { className: "air-wordmark", text: "Air" }), actions, editor.toolbar,
  ]);
  const page = el("main", { className: "launcher" }, [header, search.panel, directory, status, editor.panel]);
  root.replaceChildren(page);
  if (typeof chrome !== "undefined" && chrome.permissions && chrome.storage?.local) enableReuse(page,search.setTabs);
  const refreshField = mountSiteField(page);

  function setEditing(on: boolean) {
    page.classList.toggle("editing", on);
    directory.hidden = status.hidden = actions.hidden = search.toggle.hidden = on;
    editor.toolbar.hidden = editor.panel.hidden = !on;
    refreshField();
  }
  edit.onclick = () => {
    if (!current) return;
    const scroll = window.scrollY;
    setEditing(true);
    editor.open(current.bundle);
    window.scrollTo(0, scroll);
  };

  function show(bundle: BookmarkBundle, message?: string) {
    directory.replaceChildren(...siteGroups(bundle, siteMark));
    const sites = bundle.lists.flatMap(({ title, items }) => items.map(item => ({ ...item, group: title })));
    search.setSites(sites);
    edit.disabled = !current;
    status.textContent = message ?? (sites.length ? "" : "还没有收藏网站");
    refreshField();
  }

  function reload() {
    try { current = readCollection(localStorage, seed); }
    catch { current = null; }
    if (current) show(current.bundle);
    else show(defaultBookmarks, "暂时无法读取个人收藏，正在显示默认网站。编辑已停用。");
  }

  window.addEventListener("storage", event => {
    if (event.storageArea !== localStorage) return;
    if (event.key !== COLLECTION && event.key !== GROUP_ORDER && event.key !== null) return;
    if (current && isCurrent(localStorage, current)) return;
    if (!editor.panel.hidden) editor.conflict();
    else reload();
  });
  setEditing(false);
  reload();
}
