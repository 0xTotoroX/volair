import type { BookmarkBundle } from "./types";
import { el } from "./utils";
import { groupKeys, groupOrder } from "./group-order";
import { createSiteSearch, type SearchSite } from "./site-search";
import { mountSiteField } from "./site-field";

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

function siteLink(name: string, url: string, featured: boolean): HTMLLIElement {
  const mark = el("span", { className: "site-mark", attrs: { "aria-hidden": "true" } });
  const favicon = new URL("./_favicon/", location.href);
  favicon.search = new URLSearchParams({ pageUrl: url, size: featured ? "64" : "32" }).toString();
  const img = el("img", { attrs: { alt: "", width: "20", height: "20" } });
  img.addEventListener("load", () => { img.dataset.ink = iconInk(img); }, { once: true });
  img.addEventListener("error", () => img.remove(), { once: true });
  mark.append(el("span", { text: Array.from(name)[0] }), img);
  img.src = favicon.href;
  const label = el("span", { className: "site-name", text: name });
  return el("li", {}, [el("a", { className: "site", attrs: { href: url } }, [mark, label])]);
}

export function mountLauncher(root: HTMLElement) {
  const directory = el("nav", { id: "sites", attrs: { "aria-label": "网站收藏" } });
  const status = el("p", { className: "status", attrs: { role: "status" } });
  const search = createSiteSearch((name, url) => siteLink(name, url, false), open => {
    order.reset();
    directory.hidden = open;
    refreshField();
  });
  const header = el("header", {}, [el("h1", {}, [
    el("span", { className: "air-wordmark", text: "Air" }),
    el("img", { attrs: { src: "./icons/48.png", width: "26", height: "26", alt: "" } }),
  ]), search.toggle]);
  const page = el("main", { className: "launcher" }, [header, search.panel, directory, status]);
  root.replaceChildren(page);
  const refreshField = mountSiteField(page);

  const sections = new Map<string, { node: HTMLElement; sites: SearchSite[] }>();
  const order = groupOrder(directory, keys => {
    keys.forEach((key, i) => {
      const { node } = sections.get(key)!;
      node.classList.toggle("featured", i === 0);
      const position = directory.children[i] ?? null;
      if (node !== position) directory.insertBefore(node, position);
    });
    search.setSites(keys.flatMap(key => sections.get(key)!.sites));
    refreshField();
  });

  function show(bundle: BookmarkBundle) {
    directory.replaceChildren();
    sections.clear();
    const ids = groupKeys(bundle.lists);
    bundle.lists.forEach(({ title, items }, i) => {
      const button = el("button", { className: "group-handle", type: "button", text: title, attrs: {
        "aria-label": "调整「" + title + "」的位置", "aria-pressed": "false",
        title: "拖到另一组可交换位置，也可依次点击两个分组标题",
      } });
      button.disabled = bundle.lists.length < 2;
      button.draggable = !button.disabled;
      const node = el("section", { className: "group", attrs: { "data-group-key": ids[i] } }, [
        el("h2", {}, [button]), el("ul", {}, items.map(item => siteLink(item.name, item.url, i === 0))),
      ]);
      sections.set(ids[i], { node, sites: items.map(item => ({ ...item, group: title })) });
    });
    status.textContent = ids.length ? "" : "还没有收藏网站";
    order.load(ids);
  }

  return {
    show,
    error(message: string) { status.textContent = message; },
  };
}
