// [INPUT]: 按显示顺序排列的收藏、保存与退出回调。
// [OUTPUT]: 分组和网站的草稿编辑、拖放、撤销与导出。
// [POS]: Air 浏览器编辑界面，隔离首页导航与未提交修改。
// [PROTOCOL]: 变更时检查 air/AGENTS.md。
import type { BookmarkBundle } from "./types";
import { exportCollection, putSite, siteAddress } from "./site-edit";
import { swapGroups } from "./group-order";
import { el } from "./utils";

function action(text: string, run: () => void, className = "") {
  const button = el("button", { text, type: "button", className });
  button.onclick = run;
  return button;
}

function field(label: string, control: HTMLElement) {
  return el("label", {}, [label, control]);
}

function download(bundle: BookmarkBundle) {
  const blob = new Blob([exportCollection(bundle)], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const link = el("a", { attrs: { href: url, download: "Air-bookmarks.json" } });
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}

export function createSiteEditor(
  siteMark: (name: string, url: string) => HTMLElement,
  save: (draft: BookmarkBundle) => Promise<void>,
  exit: () => void,
) {
  let draft: BookmarkBundle;
  let original: string;
  const history: BookmarkBundle[] = [];
  // 没有网站下标时移动整个分组。
  type Source = { group: number; index?: number };
  let dragging: Source | null = null;
  const add = action("＋ 新建分组", () => editGroup(-1));
  const undo = action("撤销", undoChange);
  const backup = action("导出", () => download(draft));
  backup.title = "导出当前草稿和分组顺序";
  const cancel = action("取消", leave);
  const apply = action("保存", submit, "primary");
  const toolbar = el("div", { className: "edit-actions" }, [add, backup, undo, cancel, apply]);
  const status = el("p", { className: "edit-status", attrs: { role: "alert" } });
  const grid = el("div", { className: "edit-grid" });
  const panel = el("section", { className: "editor", attrs: { "aria-label": "编辑收藏", hidden: "" } }, [status, grid]);
  const dialog = el("dialog", { className: "edit-dialog", attrs: { "aria-labelledby": "edit-heading" } });
  panel.append(dialog);
  const dirty = () => original !== JSON.stringify(draft);

  function finish() {
    history.length = 0;
    grid.replaceChildren();
    dialog.replaceChildren();
    draft = { lists: [] };
    original = "";
    exit();
  }

  function leave() {
    if (dirty() && !confirm("放弃这次编辑的所有改动？")) return;
    finish();
  }
  async function submit() {
    if (!dirty()) return finish();
    toolbar.inert = panel.inert = true;
    try {
      await save(draft);
      finish();
    } catch (error) {
      status.textContent = error instanceof Error && !(error instanceof DOMException)
        ? error.message : "无法保存到此浏览器。草稿仍在，可导出后再试。";
      status.scrollIntoView({ block: "nearest" });
    } finally {
      toolbar.inert = panel.inert = false;
    }
  }

  function change(update: () => void, focus?: string) {
    const before = structuredClone(draft);
    update();
    if (JSON.stringify(before) !== JSON.stringify(draft)) {
      history.push(before);
      if (history.length > 50) history.shift();
    }
    render(focus);
  }

  function undoChange() {
    const previous = history.pop();
    if (!previous) return;
    draft = previous;
    render();
    (undo.hidden ? add : undo).focus({ preventScroll: true });
  }

  function form(title: string, fields: HTMLElement[], accept: () => void, remove?: { target: string; run: () => void }) {
    const error = el("p", { className: "edit-status", attrs: { role: "alert" } });
    const controls = el("div", { className: "dialog-actions" }, [
      remove && action("删除", () => {
        if (confirm("从草稿中删除" + remove.target + "？")) {
          dialog.close();
          remove.run();
        }
      }, "remove"),
      action("取消", () => dialog.close()),
      el("button", { type: "submit", text: "确定", className: "primary" }),
    ]);
    const body = el("form", { attrs: { autocomplete: "off" } }, [
      el("h2", { id: "edit-heading", text: title }), ...fields, error, controls,
    ]);
    body.onsubmit = event => {
      event.preventDefault();
      try { accept(); dialog.close(); }
      catch (e) { error.textContent = (e as Error).message; }
    };
    dialog.replaceChildren(body);
    dialog.showModal();
    body.querySelector("input")?.select();
  }

  function editGroup(g: number) {
    const { lists } = draft;
    const group = lists[g];
    const name = el("input", { value: group?.title ?? "", placeholder: "分组名称" });
    form(group ? "编辑分组" : "新建分组", [field("名称", name)], () => {
      const title = name.value.trim();
      if (!title) throw new Error("请输入分组名称。");
      if (group?.title !== title && lists.some(list => list.title === title)) throw new Error("已有同名分组，请换个名称。");
      change(() => {
        if (group) group.title = title;
        else lists.push({ title, items: [] });
      }, group ? heading(g) : addSite(lists.length));
    }, group && !group.items.length ? {
      target: `空分组「${group.title}」`,
      run: () => change(() => lists.splice(g, 1), heading(Math.min(g, lists.length - 2))),
    } : undefined);
  }

  function editSite(g: number, index: number) {
    const { lists } = draft;
    const current = lists[g].items[index];
    const name = el("input", { value: current?.name ?? "", placeholder: "留空使用域名" });
    const url = el("input", { value: current?.url ?? "", placeholder: "example.com", attrs: {
      spellcheck: "false", inputmode: "url", autocapitalize: "none",
    } });
    const group = el("select");
    lists.forEach(({ title }, i) => {
      const label = title || "未命名分组";
      const duplicate = lists.some((list, j) => j !== i && (list.title || "未命名分组") === label);
      group.add(new Option(duplicate ? label + "（第 " + (i + 1) + " 组）" : label, String(i)));
    });
    group.selectedIndex = g;
    const fields = [field("名称", name), field("网址", url)];
    if (lists.length > 1) fields.push(field("分组", group));
    form(current ? "编辑网站" : "添加网站", fields, () => {
      const href = siteAddress(url.value);
      const site = { name: name.value.trim() || new URL(href).hostname, url: href };
      const to = group.selectedIndex;
      const at = current && g === to ? index : lists[to].items.length;
      change(() => putSite(draft, g, index, to, at, site), row(to, at));
    }, current ? {
      target: `网站「${current.name}」`,
      run: () => change(() => lists[g].items.splice(index, 1), addSite(g)),
    } : undefined);
  }

  const heading = (g: number) => `[data-group="${g}"] .edit-title`;
  const addSite = (g: number) => `[data-group="${g}"] .add-site`;
  const row = (g: number, i: number) => `[data-group="${g}"] [data-index="${i}"]`;

  function render(focus?: string) {
    undo.hidden = !history.length;
    cancel.hidden = !dirty();
    apply.textContent = cancel.hidden ? "完成" : "保存";
    const sections = draft.lists.map(({ title, items }, g) => {
      const label = title || "未命名分组";
      const edit = action(label, () => editGroup(g), "edit-title");
      edit.setAttribute("aria-label", "编辑分组「" + label + "」");
      edit.title = items.length ? "点击改名，移空后可删除" : "点击改名或删除空分组";
      if (draft.lists.length > 1) {
        edit.title += "，拖到另一组可交换位置";
        movable(edit, { group: g });
      }
      const create = action("＋", () => editSite(g, -1), "add-site");
      create.title = "添加网站到「" + label + "」";
      create.setAttribute("aria-label", create.title);
      const names = new Set<string>();
      const repeated = new Set<string>();
      for (const { name } of items) {
        if (names.has(name)) repeated.add(name);
        names.add(name);
      }
      const sites = items.map(({ name, url }, i) => {
        const button = action("", () => editSite(g, i), "edit-site");
        button.dataset.index = String(i);
        button.title = url;
        movable(button, { group: g, index: i });
        button.append(siteMark(name, url), el("span", { text: name, className: "site-name" }));
        if (repeated.has(name)) {
          const { host, pathname } = new URL(url);
          button.append(el("span", { text: host + (pathname === "/" ? "" : pathname), className: "site-host" }));
        }
        return button;
      });
      return el("section", { attrs: { "data-group": String(g) } }, [el("h2", {}, [edit, create]), ...sites]);
    });
    grid.replaceChildren(...sections);
    if (!sections.length) grid.append(el("p", { text: "还没有分组", className: "status" }));
    if (focus) queueMicrotask(() => (grid.querySelector<HTMLElement>(focus) ?? add).focus());
  }

  function move({ group, index }: Source, to: number, at: number) {
    if (!draft.lists[to]) return;
    if (index === undefined) {
      if (group !== to) change(() => swapGroups(draft, group, to), heading(to));
      return;
    }
    const site = draft.lists[group].items[index];
    const last = draft.lists[to].items.length - (group === to ? 1 : 0);
    if (at < 0 || at > last || (group === to && at === index)) return;
    change(() => putSite(draft, group, index, to, at, site), row(to, at));
  }

  function movable(button: HTMLButtonElement, source: Source) {
    const isGroup = source.index === undefined;
    button.draggable = true;
    button.ondragstart = event => {
      if (!event.dataTransfer) return;
      dragging = source;
      event.dataTransfer.effectAllowed = "move";
      event.dataTransfer.setData(isGroup ? "application/x-air-group" : "application/x-air-site", "move");
      (isGroup ? button.closest("section")! : button).classList.add("dragging");
    };
    button.setAttribute("aria-keyshortcuts", "Alt+ArrowUp Alt+ArrowDown");
    button.onkeydown = event => {
      if (!event.altKey || event.metaKey || event.ctrlKey || event.shiftKey || event.isComposing || dragging) return;
      if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;
      event.preventDefault();
      const step = event.key === "ArrowUp" ? -1 : 1;
      if (source.index === undefined) move(source, source.group + step, 0);
      else move(source, source.group, source.index + step);
    };
  }

  function clearDrop() {
    grid.querySelector(".insert-before, .insert-after, .swap-target")
      ?.classList.remove("insert-before", "insert-after", "swap-target");
  }
  function dropTarget(event: DragEvent) {
    const target = event.target instanceof Element ? event.target : null;
    const section = target?.closest<HTMLElement>("[data-group]");
    if (!dragging || !section) return;
    const to = Number(section.dataset.group);
    if (dragging.index === undefined) {
      if (dragging.group === to) return;
      section.classList.add("swap-target");
      return { to, at: 0 };
    }
    const item = target?.closest<HTMLElement>("[data-index]");
    const box = item?.getBoundingClientRect();
    const after = box && event.clientY > box.top + box.height / 2;
    const marker = item ?? section.lastElementChild!;
    marker.classList.add(!item || after ? "insert-after" : "insert-before");
    const before = item ? Number(item.dataset.index) + (after ? 1 : 0) : draft.lists[to].items.length;
    return { to, at: before - (to === dragging.group && before > dragging.index ? 1 : 0) };
  }
  grid.ondragover = event => {
    clearDrop();
    if (dropTarget(event)) event.preventDefault();
  };
  grid.ondragleave = event => {
    if (!(event.relatedTarget instanceof Node && grid.contains(event.relatedTarget))) clearDrop();
  };
  function endDrag() {
    dragging = null;
    clearDrop();
    grid.querySelector(".dragging")?.classList.remove("dragging");
  }
  grid.ondragend = endDrag;
  grid.ondrop = event => {
    clearDrop();
    const dest = dropTarget(event);
    if (!dest || !dragging) return;
    event.preventDefault();
    const source = dragging;
    endDrag();
    move(source, dest.to, dest.at);
  };
  document.addEventListener("keydown", event => {
    if (panel.hidden || panel.inert || dialog.open || event.isComposing || event.keyCode === 229) return;
    if (dragging) return;
    if (event.key === "Escape") leave();
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "z" && !event.shiftKey) {
      event.preventDefault();
      undoChange();
    }
  });
  window.addEventListener("beforeunload", event => {
    if (!panel.hidden && (dirty() || dialog.open)) event.preventDefault();
  });
  return {
    toolbar, panel,
    open(bundle: BookmarkBundle) {
      original = JSON.stringify(bundle);
      draft = structuredClone(bundle);
      status.textContent = "";
      render();
      add.focus({ preventScroll: true });
    },
    conflict() {
      status.textContent = "其他窗口已修改收藏。可先导出草稿，再取消编辑查看最新内容。";
    },
  };
}
