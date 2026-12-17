import { el } from "./utils";

export type SearchSite = { name: string; url: string; group: string };

export function searchSites(sites: SearchSite[], value: string): SearchSite[] {
  const query = value.trim().toLowerCase();
  if (!query) return sites;
  const words = query.split(/\s+/);
  return sites.flatMap(site => {
    const name = site.name.toLowerCase();
    const text = [name, site.url, site.group].join(" ").toLowerCase();
    if (!words.every(word => text.includes(word))) return [];
    const rank = name === query ? 0 : name.startsWith(query) ? 1 : name.includes(query) ? 2 : 3;
    return [{ site, rank }];
  }).sort((a, b) => a.rank - b.rank).map(match => match.site);
}

export function createSiteSearch(makeLink: (name: string, url: string) => HTMLLIElement,
                                 onToggle: (open: boolean) => void) {
  let sites: SearchSite[] = [];
  const rows = new Map<SearchSite, HTMLLIElement>();
  let returnTo: HTMLElement | null = null;
  let returnScroll = 0;
  const icon = el("span", { className: "search-icon", attrs: { "aria-hidden": "true" } });
  const label = el("span", { text: "搜索" });
  const toggle = el("button", { className: "search-toggle", type: "button", attrs: {
    "aria-label": "搜索收藏网站", "aria-expanded": "false", "aria-controls": "site-search",
    "aria-keyshortcuts": "/", title: "搜索收藏网站（/）",
  } }, [icon, label]);
  const input = el("input", { type: "search", placeholder: "输入网站名称、域名或分组", attrs: {
    "aria-label": "搜索收藏网站", "aria-controls": "search-results", autocomplete: "off",
    spellcheck: "false", enterkeyhint: "go",
  } });
  const count = el("span", { className: "search-count", attrs: { role: "status", "aria-live": "polite" } });
  const results = el("ul", { id: "search-results", attrs: { "aria-label": "搜索结果" } });
  const empty = el("p", { className: "search-empty", text: "没有匹配的网站", attrs: { hidden: "" } });
  const panel = el("section", { className: "site-search", id: "site-search", attrs: { role: "search", hidden: "" } }, [
    el("div", { className: "query-line" }, [input, count]), results, empty,
  ]);

  function update() {
    if (panel.hidden) return;
    const matches = searchSites(sites, input.value);
    panel.classList.toggle("has-query", !!input.value.trim());
    results.replaceChildren(...matches.map(site => {
      const saved = rows.get(site);
      if (saved) return saved;
      const row = makeLink(site.name, site.url);
      const link = row.querySelector("a")!;
      const parsed = new URL(site.url);
      link.append(el("span", { className: "result-host", text: parsed.host }), el("span", {
        className: "result-group", text: site.group,
      }));
      rows.set(site, row);
      return row;
    }));
    count.textContent = matches.length + " 个网站";
    empty.hidden = matches.length !== 0;
    if (!matches.length) empty.textContent = input.value.trim() ? "没有匹配的网站" : "还没有收藏网站";
  }

  function open() {
    if (panel.hidden) {
      returnTo = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      returnScroll = window.scrollY;
      panel.hidden = false;
      toggle.setAttribute("aria-expanded", "true");
      toggle.setAttribute("aria-label", "返回收藏");
      toggle.title = "返回收藏（Esc）";
      label.textContent = "返回收藏";
      onToggle(true);
      update();
      window.scrollTo(0, 0);
    }
    input.focus();
  }
  function close() {
    input.value = "";
    panel.hidden = true;
    toggle.setAttribute("aria-expanded", "false");
    toggle.setAttribute("aria-label", "搜索收藏网站");
    toggle.title = "搜索收藏网站（/）";
    label.textContent = "搜索";
    onToggle(false);
    const target = returnTo?.isConnected && returnTo !== document.body ? returnTo : toggle;
    target.focus({ preventScroll: true });
    window.scrollTo(0, returnScroll);
  }
  toggle.addEventListener("click", () => panel.hidden ? open() : close());
  input.addEventListener("input", update);
  document.addEventListener("keydown", event => {
    if (toggle.hidden || event.isComposing || event.keyCode === 229 || event.metaKey || event.ctrlKey || event.altKey) return;
    const active = document.activeElement;
    if (event.key === "/" && active !== input) {
      event.preventDefault();
      open();
      return;
    }
    if (panel.hidden) return;
    if (event.key === "Escape") {
      event.preventDefault();
      close();
    } else if (active === input && event.key === "Enter" && input.value.trim()) {
      event.preventDefault();
      results.querySelector("a")?.click();
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      const links = Array.from(results.querySelectorAll("a"));
      const at = links.indexOf(active as HTMLAnchorElement);
      if (!links.length || (active !== input && at < 0)) return;
      event.preventDefault();
      const next = event.key === "ArrowDown" ? Math.min(at + 1, links.length - 1)
        : active === input ? links.length - 1 : at - 1;
      (links[next] ?? input).focus();
    }
  });
  return {
    toggle, panel,
    setSites(value: SearchSite[]) {
      const active = document.activeElement;
      const previous = results.contains(active) && active instanceof HTMLAnchorElement ? active.href : null;
      sites = value;
      rows.clear();
      update();
      if (previous) {
        const restored = Array.from(results.querySelectorAll("a")).find(link => link.href === previous);
        (restored ?? input).focus({ preventScroll: true });
      }
    },
  };
}
