// [INPUT] Obsidian 侧栏、目录快照、用户手势和功能生命周期。
// [OUTPUT] 可逐级跳转的目录路径、按需搜索、一级展开、聚焦与回退、预览及受保护的文件操作。
// [POS] 导航独立 ItemView，文件身份只在当前视图内使用。
// [PROTOCOL] 事件限本视图；异步返回时核对视图及对象，关闭后不更新。
import { ItemView, Menu, Notice, Scope, setIcon, type Modal, type TAbstractFile as Item,
  type TFile, type TFolder, type WorkspaceLeaf } from "obsidian";
import { iconButton } from "../design";
import type { FeatureScope } from "../features";
import type { Library } from "../library";
import { VaultBusy } from "../vault-guard";
import { capture, changeFiles, type Change } from "./changes";
import { ancestorsOf, Breadcrumbs } from "./breadcrumbs";
import { outline, revealPath, type BranchRow } from "./outline";
import { fileActions, pathActions } from "./menu";
import { exporter, trackPointer } from "./drag";
import { MoveDialog, nameDialog, trashDialog } from "./dialogs";
import { current, directory, excerpt, folder, initialBranches, markdown, publicItem, recent, reorder,
  Selection, sorted, sorts, title, type Sort } from "./model";

export const TYPE = "air-navigation";
export const NAV_ICON = "folder-tree";
const dragType = "application/x-air-navigation";
type Place = { parent: TFolder; scroll: number; cursor?: Item; expanded: Set<TFolder> };
type Destination = Partial<Omit<Place, "parent">> & { remember?: boolean; origin?: Place };
type Drag = { sources: ReturnType<typeof capture>[]; parent: TFolder };
type Position = "before" | "after" | "into";

export class NavigationView extends ItemView {
  private parentFolder: TFolder;
  private history: Place[] = [];
  private expanded = new Set<TFolder>();
  private firstClick?: { item: TFolder; place: Place };
  private settleScroll?: ReturnType<typeof setTimeout>;
  private selection = new Selection();
  private rows: Item[] = [];
  private listing = new Map<Item, HTMLElement>();
  private search!: HTMLInputElement;
  private list!: HTMLElement;
  private path!: Breadcrumbs;
  private bar!: HTMLElement;
  private finder!: HTMLElement;
  private preview!: HTMLElement;
  private menu?: Menu;
  private modal?: Modal;
  private drag?: Drag;
  private stopPointer?: () => void;
  private dragTarget?: HTMLElement;
  private suppressClick = false;
  private rowItems = new WeakMap<HTMLElement, Item>();
  private showingRecent = false;
  private browsing?: Place;
  private revision = 0;
  private generation = 0;
  private previewToken = 0;
  private previewItem?: Item;
  private running = false;
  private opening = false;
  private releaseKeys?: () => void;
  private refreshPending = false;

  constructor(leaf: WorkspaceLeaf, private ctx: Library, private owner: () => FeatureScope | undefined) {
    super(leaf);
    this.parentFolder = this.app.vault.getRoot();
  }

  getViewType() { return TYPE; }
  getDisplayText() { return "单栏导航"; }
  getIcon() { return NAV_ICON; }
  get active() { return this.running && !!this.owner()?.active; }
  private get root() { return this.app.vault.getRoot(); }
  private get results() { return this.showingRecent || !!this.search.value.trim(); }
  private get followOn() { return this.ctx.config.option("navigationFollow") !== false; }
  private orderKey(parent = this.parentFolder) { return "air-library:navigation-order:" + parent.path; }
  private get sort(): Sort {
    const option = this.ctx.config.option("navigationSort");
    return typeof option === "string" && Object.hasOwn(sorts, option) ? option as Sort : "name";
  }

  async onOpen() {
    if (this.owner()?.active) this.start();
    else this.app.workspace.onLayoutReady(() => {
      if (this.leaf.view !== this) return;
      if (this.owner()?.active) this.start();
      else this.leaf.detach();
    });
  }

  async onClose() { this.stop(); }

  onResize() { if (this.active) this.path?.fit(); }

  stop() {
    this.running = false;
    this.releaseKeys?.();
    this.generation++;
    this.hidePreview();
    this.menu?.hide();
    this.modal?.close();
    this.endDrag();
    this.history = [];
    this.browsing = undefined;
    this.firstClick = undefined;
    this.expanded.clear();
    clearTimeout(this.settleScroll);
    this.rows = [];
    this.listing.clear();
    this.selection.reset();
    this.contentEl.onkeydown = null;
    this.contentEl.onpointerdown = null;
    this.contentEl.replaceChildren();
  }

  start() {
    if (this.running || !this.owner()?.active) return;
    this.running = true;
    const el = this.contentEl;
    el.replaceChildren();
    el.addClass("air-navigation");
    // macOS 取消拖放时有时不会回送 dragend，下次交互不能被旧拖放挡住。
    el.onpointerdown = () => {
      this.list.classList.toggle("air-n-keyboard", false);
      this.suppressClick = false;
    };
    const bar = this.bar = el.createDiv("air-n-bar");
    const origin = bar.createSpan("air-n-origin");
    origin.setAttribute("aria-hidden", "true");
    setIcon(origin, NAV_ICON);
    this.path = new Breadcrumbs(bar, item => this.jump(item), event => this.ancestors(event));
    iconButton(bar, "search", "搜索全库  /", () => this.openSearch());
    const add = iconButton(bar, "plus", "新建", () => {});
    add.onclick = e => this.createMenu(e, this.parentFolder);
    const options = iconButton(bar, "ellipsis", "排序、最近和跟随", () => {});
    options.onclick = e => this.options(e);
    const finder = this.finder = el.createDiv("air-n-bar air-n-finder");
    finder.hidden = true;
    const glass = finder.createSpan("air-n-origin");
    setIcon(glass, "search");
    this.search = finder.createEl("input", { attr: { type: "search", placeholder: "搜索全库", "aria-label": "搜索全库" } });
    this.search.oninput = () => this.query(false);
    iconButton(finder, "x", "关闭搜索", () => this.closeSearch());
    this.list = el.createDiv({ cls: "air-n-list",
      attr: { role: "listbox", "aria-label": "目录和文件", "aria-multiselectable": "true", tabindex: "0" } });
    this.preview = el.createDiv({ cls: "air-n-preview", attr: { role: "status" } });
    this.list.oncontextmenu = e => this.createMenu(e, this.parentFolder);
    // 宿主在 DOM 冒泡前处理 F2 和删除，列表有焦点时先由导航接管。
    const keys = new Scope(this.app.scope);
    keys.register(null, null, e => {
      if (this.active && (e.target === this.list || e.target === this.search)) {
        this.keyboard(e);
        if (e.defaultPrevented) return false;
      }
    });
    this.search.onfocus = this.list.onfocus = () => {
      if (this.releaseKeys) return;
      this.app.keymap.pushScope(keys);
      this.releaseKeys = () => {
        this.releaseKeys = undefined;
        this.app.keymap.popScope(keys);
      };
    };
    this.search.onblur = this.list.onblur = () => this.releaseKeys?.();
    el.onkeydown = e => { if (!e.defaultPrevented) this.keyboard(e); };
    // 初次进入只展开一级。刷新、切换侧栏和退出搜索都不重置手动开合。
    this.parentFolder = this.root;
    this.expanded = initialBranches(this.ctx);
    this.refresh();
    const active = this.app.workspace.getActiveFile();
    if (active && this.followOn && this.listing.has(active) && publicItem(this.ctx, active)) {
      this.selection.choose(this.rows, active);
      this.paint(false);
    }
  }

  focusList() { if (this.active) this.list.focus({ preventScroll: true }); }

  private place(): Place {
    return { parent: this.parentFolder, cursor: this.selection.cursor, scroll: this.list.scrollTop, expanded: new Set(this.expanded) };
  }

  private openSearch() {
    if (this.showingRecent) this.restore();
    this.bar.hidden = true;
    this.finder.hidden = false;
    this.search.focus();
    this.search.select();
  }

  private closeSearch() {
    if (this.results) this.restore();
    this.finder.hidden = true;
    this.bar.hidden = false;
    this.focusList();
  }

  private query(recent: boolean) {
    this.showingRecent = recent;
    if (recent) this.search.value = "";
    if (!this.results) {
      this.restore();
      // 清空文本后继续接受输入，Esc 和关闭按钮才退出搜索。
      this.openSearch();
      return;
    }
    this.browsing ??= this.place();
    this.selection.reset();
    this.refresh();
    this.list.scrollTop = 0;
  }

  private restore() {
    const place = this.browsing ?? this.place();
    this.go(place.parent, { ...place, remember: false });
  }

  private go(parent: TFolder, options: Destination = {}) {
    const { cursor, scroll, remember = true, expanded = new Set<TFolder>(), origin } = options;
    if (!this.active || !current(this.ctx, parent)) return;
    if (remember && this.parentFolder !== parent) {
      this.history.push(origin ?? this.browsing ?? this.place());
      if (this.history.length > 80) this.history.shift();
    }
    this.browsing = undefined;
    this.showingRecent = false;
    this.search.value = "";
    this.finder.hidden = true;
    this.bar.hidden = false;
    this.firstClick = undefined;
    this.expanded = expanded;
    this.parentFolder = parent;
    this.selection.reset();
    this.refresh();
    this.list.scrollTop = scroll ?? 0;
    if (cursor && this.rows.includes(cursor)) {
      this.selection.choose(this.rows, cursor);
      this.paint(scroll === undefined);
    }
  }

  private back() {
    if (this.results) this.restore();
    else {
      let last = this.history.pop();
      while (last && !current(this.ctx, last.parent)) last = this.history.pop();
      if (last) this.go(last.parent, { ...last, remember: false });
      else this.up();
    }
    this.focusList();
  }

  private up() {
    if (this.results) this.restore();
    else {
      const parent = this.parentFolder.parent;
      const prior = this.history.at(-1);
      if (parent && (prior?.parent === parent || prior?.cursor === this.parentFolder)) { this.back(); return; }
      if (parent) this.go(parent, { cursor: this.parentFolder, remember: false });
      else this.go(this.root);
    }
    this.focusList();
  }

  locate(file: Item) {
    if (!this.active || !file.parent || !publicItem(this.ctx, file)) return false;
    const path = revealPath(this.parentFolder, file);
    const parent = path ? this.parentFolder : this.root;
    const chain = path ?? revealPath(parent, file);
    if (!chain || chain.some(dir => !publicItem(this.ctx, dir))) return false;
    const expanded = new Set(this.expanded);
    for (const dir of chain) expanded.add(dir);
    this.go(parent, { cursor: file, expanded });
    return this.rows.includes(file);
  }

  follow(file: TFile) {
    if (this.showingRecent && this.active) this.refresh(true);
    if (!this.active || !this.followOn || this.results || this.drag || this.modal || this.menu || this.opening ||
      !this.finder.hidden || this.search === this.contentEl.ownerDocument.activeElement) return;
    if (this.selection.cursor !== file || !this.listing.has(file)) this.locate(file);
  }

  modified(item: Item) {
    if (item === this.previewItem) this.hidePreview();
    return !!this.search.value.trim() ||
      (!this.showingRecent && this.sort === "mtime" && this.listing.has(item));
  }

  // 只更新本人明确改动的一级目录，不重置其他手动开合。收紧保护时撤回旧位置。
  reclassify(paths: string[]) {
    const changed = new Set(paths);
    const visible = initialBranches(this.ctx);
    const protectedPath = (item: Item) => changed.has(item.path.split("/", 1)[0]) && !publicItem(this.ctx, item);
    this.firstClick = undefined;
    this.history = this.history.filter(place => !protectedPath(place.parent));
    if (this.browsing && protectedPath(this.browsing.parent)) this.browsing = undefined;
    const sets = [this.expanded, ...this.history.map(p => p.expanded)];
    if (this.browsing) sets.push(this.browsing.expanded);
    for (const set of sets) {
      for (const item of set) if (protectedPath(item)) set.delete(item);
      for (const item of visible) if (changed.has(item.path)) set.add(item);
    }
    if (protectedPath(this.parentFolder)) this.go(this.root, { expanded:this.expanded, remember:false });
    else this.refresh();
  }

  private toggle(dir: TFolder, clicks = 0) {
    if (this.results) { this.go(dir); return; }
    const prior = this.firstClick;
    if (clicks === 2 && prior?.item === dir && prior.place.parent === this.parentFolder) {
      // 第二击只聚焦。回到双击前的分支和滚动位置，不再切换一次开合。
      this.go(dir, { expanded: new Set(prior.place.expanded), origin: prior.place });
      return;
    }
    this.firstClick = clicks === 1 ? { item: dir, place: this.place() } : undefined;
    if (!this.expanded.delete(dir)) this.expanded.add(dir);
    this.refresh(false, dir);
  }

  private branches(parent: TFolder) {
    const data = directory(this.ctx);
    const sort = this.sort;
    for (const dir of this.expanded) if (!current(this.ctx, dir)) this.expanded.delete(dir);
    return outline(parent, this.expanded, dir =>
      sorted(data.children(dir), sort, this.app.loadLocalStorage(this.orderKey(dir))));
  }

  refresh(recheck = false, anchor?: TFolder) {
    if (!this.active) return;
    if (this.drag) {
      if (this.rows.every(item => current(this.ctx, item))) { this.refreshPending = true; return; }
      this.refreshPending = false;
      this.endDrag();
    }
    if (this.previewItem && !publicItem(this.ctx, this.previewItem)) this.hidePreview();
    if (!current(this.ctx, this.parentFolder)) {
      recheck = false;
      this.parentFolder = this.root;
      this.browsing = undefined;
    }
    const parent = this.parentFolder;
    const name = this.app.vault.getName();
    const term = this.search.value.trim();
    const tree = this.results ? undefined : this.branches(parent);
    const next = tree ? tree.map(row => row.item)
      : this.showingRecent ? recent(this.ctx) : directory(this.ctx).search(term);
    const path = parent.isRoot() ? name : parent.path;
    if (recheck && this.path.matches(parent, path, this.showingRecent) && next.length === this.rows.length &&
      next.every((item, i) => item === this.rows[i] && this.listing.get(item)?.title === item.path)) return;
    // 文件系统事件可能先于重绘改变上一行，只有前缀未变才能复用旧节点。
    const index = anchor && tree ? next.indexOf(anchor) : -1;
    const keep = index >= 0 && next.slice(0, index + 1).every((item, i) =>
      this.rows[i] === item && this.listing.get(item)?.title === item.path) ? index : -1;
    this.revision++;
    this.hidePreview();
    this.rows = next;
    // 库根不画连线，与是否有可返回的历史无关。搜索和最近列表沿用各自的布局。
    const atRoot = parent.isRoot() && !this.results;
    this.contentEl.classList.toggle("air-n-at-root", atRoot);
    this.path.show(parent, name, path, this.showingRecent);
    this.selection.reset(this.rows);
    const scroll = this.list.scrollTop;
    clearTimeout(this.settleScroll);
    this.list.style.paddingBottom = "";
    this.list.setAttribute("role", tree ? "tree" : "listbox");
    // 保留第一击的行节点，浏览器才能按系统的双击间隔识别同一个目标。
    if (keep >= 0 && anchor && tree) {
      const node = this.listing.get(anchor)!;
      while (node.nextElementSibling) node.nextElementSibling.remove();
      let after = false;
      for (const item of this.listing.keys()) {
        if (after) this.listing.delete(item);
        if (item === anchor) after = true;
      }
      this.setExpansion(node, tree[keep]);
    } else {
      this.listing.clear();
      this.list.replaceChildren();
    }
    for (let i = keep + 1; i < next.length; ++i) this.row(next[i], tree?.[i]);
    if (!this.rows.length) this.list.createDiv({ cls: "air-n-empty",
      text: this.results ? "暂无匹配项" : "此目录为空" });
    // 底部收起长分支时暂时维持点击位置，避免第二击落在另一行。
    if (anchor && scroll > 0) {
      const gap = scroll + this.list.clientHeight - this.list.scrollHeight;
      if (gap > 0) {
        this.list.style.paddingBottom = gap + "px";
        this.settleScroll = setTimeout(() => { this.list.style.paddingBottom = ""; }, 900);
      }
    }
    this.list.scrollTop = scroll;
    this.paint(false);
  }

  private setExpansion(row: HTMLElement, branch: BranchRow) {
    row.setAttribute("aria-expanded", String(branch.open));
    row.classList.toggle("air-n-empty-branch", branch.empty);
  }

  private row(item: Item, branch?: BranchRow) {
    const path = item.path;
    const row = this.list.createDiv({ cls: "air-n-row", attr: { role: branch ? "treeitem" : "option", title: path } });
    if (branch) {
      row.setAttribute("aria-level", String(branch.depth + 1));
      row.classList.toggle("air-n-last", branch.last);
      row.style.setProperty("--air-n-depth", String(branch.depth));
      for (const depth of branch.rails) {
        const stem = row.createSpan("air-n-stem");
        stem.setAttribute("aria-hidden", "true");
        stem.style.setProperty("--air-n-depth", String(depth));
      }
      if (folder(item)) this.setExpansion(row,branch);
    }
    row.id = "air-n-" + this.revision + "-" + this.listing.size;
    this.listing.set(item, row);
    this.rowItems.set(row, item);
    const icon = row.createSpan("air-n-icon");
    setIcon(icon, folder(item) ? "folder" : markdown(item) ? "file-text" : "file");
    const label = row.createDiv("air-n-label");
    label.createDiv({ text: title(item) });
    if (this.results) label.createDiv({ cls: "air-n-location", text: item.parent?.isRoot() ?
      this.app.vault.getName() : item.parent?.path });
    const valid = () => this.active && current(this.ctx, item, path) &&
      (!this.results || publicItem(this.ctx, item));
    row.onclick = e => {
      e.stopPropagation();
      if (this.suppressClick && e.detail) { this.suppressClick = false; return; }
      if (!valid()) return;
      this.focusList();
      const toggle = e.metaKey || e.ctrlKey;
      this.selection.choose(this.rows, item, e.shiftKey, toggle);
      this.paint(false);
      if (toggle || e.shiftKey) { this.firstClick = undefined; return; }
      if (folder(item)) this.toggle(item, e.detail);
      else if (e.detail < 2) void this.enter(item);
    };
    const more = iconButton(row, "ellipsis", "操作 " + item.name, () => {});
    more.tabIndex = -1;
    more.classList.add("air-n-more");
    more.onclick = row.oncontextmenu = e => {
      e.stopPropagation();
      e.preventDefault();
      if (!valid()) return;
      if (!this.selection.items.has(item)) this.selection.choose(this.rows, item);
      this.paint(false);
      this.itemMenu(e, [...this.selection.items]);
    };
    row.draggable = !this.results;
    this.dragHandlers(row, item, valid);
  }

  private paint(scroll = true) {
    this.hidePreview();
    const { cursor, items } = this.selection;
    this.list.removeAttribute("aria-activedescendant");
    const label = this.results ? "匹配项目" : "目录和文件";
    this.list.setAttribute("aria-label", items.size > 1 ? label + "，已选 " + items.size + " 项" : label);
    for (const [item, row] of this.listing) {
      row.setAttribute("aria-selected", String(items.has(item)));
      row.classList.toggle("is-cursor", item === cursor);
      if (item !== cursor) continue;
      this.list.setAttribute("aria-activedescendant", row.id);
      if (scroll) row.scrollIntoView({ block: "nearest" });
    }
  }

  private async enter(item: Item) {
    if (!this.active || this.opening || !current(this.ctx, item) || (this.results && !publicItem(this.ctx, item))) return;
    if (folder(item)) { this.go(item); return; }
    if (this.results) this.locate(item);
    const file = item as TFile, path = file.path, { workspace, vault } = this.app;
    const registry = (this.app as typeof this.app & { viewRegistry?: { isExtensionRegistered?(key: string): boolean } }).viewRegistry;
    if (registry?.isExtensionRegistered?.(file.extension) === false) {
      new Notice("尚无可用的文件阅读器。");
      return;
    }
    const live = () => this.active && current(this.ctx, file, path);
    this.opening = true;
    try {
      let existing: WorkspaceLeaf | undefined;
      workspace.iterateAllLeaves(leaf => {
        if (leaf.getRoot() === workspace.rootSplit && leaf.getViewState().state?.file === path) existing ??= leaf;
      });
      let leaf: WorkspaceLeaf;
      if (existing) {
        leaf = existing;
        this.list.blur();
        // 先等侧栏的点击分发和延迟标签挂载完成，避免宿主稍后将焦点交还侧栏。
        await new Promise<void>(resolve => requestAnimationFrame(() => resolve()));
        if (!live() || leaf.getViewState().state?.file !== path) return;
        await leaf.loadIfDeferred?.();
        if (!live() || leaf.getViewState().state?.file !== path) return;
        await workspace.revealLeaf(leaf);
        if (!live() || leaf.getViewState().state?.file !== path) return;
        workspace.setActiveLeaf(leaf, { focus: true });
      } else {
        // 和星轨一致，避免仅打开 CRLF 笔记就被编辑器改写。
        const readOnly = markdown(file) && (await vault.cachedRead(file)).includes("\r\n");
        if (!live()) return;
        leaf = workspace.getLeaf("tab");
        await leaf.openFile(file, readOnly ? { active: true, state: { mode: "preview" } } : { active: true });
      }
      // 侧栏焦点与主区标签的切换可能分两帧完成。只在原目标仍有效时重试。
      const matches = () => live() && leaf.getViewState().state?.file === path;
      if (!matches()) return;
      if (markdown(file) && workspace.getActiveFile() !== file) {
        await new Promise<void>(resolve => requestAnimationFrame(() => resolve()));
        if (!matches()) return;
        if (workspace.getActiveFile() !== file && (workspace.activeLeaf === this.leaf || workspace.activeLeaf === leaf)) {
          const crlf = (await vault.cachedRead(file)).includes("\r\n");
          if (!matches() || (workspace.activeLeaf !== this.leaf && workspace.activeLeaf !== leaf)) return;
          await leaf.openFile(file, crlf ? { active: true, state: { mode: "preview" } } : { active: true });
          if (!matches()) return;
          workspace.setActiveLeaf(leaf, { focus: true });
        }
        if (workspace.getActiveFile() !== file) new Notice("未确认当前文件，请先在主区选中目标标签。");
      }
    } catch { if (this.active) new Notice("无法打开，请检查文件及对应阅读器。"); }
    finally { this.opening = false; }
  }

  private hidePreview() {
    this.previewToken++;
    this.previewItem = undefined;
    this.preview?.replaceChildren();
  }

  private async showPreview(item: Item) {
    this.hidePreview();
    if (!markdown(item) || !publicItem(this.ctx, item)) { new Notice("只能预览非私密的 Markdown 笔记。"); return; }
    this.previewItem = item;
    const token = this.previewToken;
    try {
      const data = await excerpt(this.ctx, item);
      if (!data || !this.active || token !== this.previewToken || !publicItem(this.ctx, item)) return;
      this.preview.createDiv({ text: data.body || "空笔记" });
      if (data.tags.length) this.preview.createSpan({ text: data.tags.join(" ") });
      this.listing.get(item)?.scrollIntoView({ block: "nearest" });
    } catch { if (this.active && token === this.previewToken) new Notice("暂时无法读取预览。"); }
  }

  private keyboard(e: KeyboardEvent) {
    if (!this.active || e.isComposing || e.altKey) return;
    this.list.classList.toggle("air-n-keyboard", true);
    const mod = e.metaKey || e.ctrlKey;
    const { rows, selection } = this;
    const index = selection.cursor ? rows.indexOf(selection.cursor) : -1;
    const selected = [...selection.items];
    if (this.drag && e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      this.endDrag();
      return;
    }
    if (e.target === this.search) {
      if (e.key === "Escape") this.closeSearch();
      else if (e.key === "ArrowDown" || e.key === "Enter") {
        this.focusList();
        if (rows.length) {
          selection.choose(rows, rows[0]);
          this.paint();
          if (e.key === "Enter") void this.enter(rows[0]);
        }
      } else return;
    } else if (e.key === "/" && !mod) {
      this.openSearch();
    } else if (e.target !== this.list) return;
    else if (mod && e.key.toLowerCase() === "a") {
      selection.items = new Set(rows);
      selection.cursor ??= rows[0];
      this.paint(false);
    } else if (mod && e.key === " ") {
      if (selection.cursor) selection.choose(rows, selection.cursor, false, true);
      this.paint();
    } else if (e.key === "ArrowDown" || e.key === "ArrowUp" || e.key === "Home" || e.key === "End") {
      const next = e.key === "Home" ? 0 : e.key === "End" ? rows.length - 1 :
        Math.max(0, Math.min(rows.length - 1, index + (e.key === "ArrowDown" ? 1 : -1)));
      if (rows[next]) {
        if (mod) selection.cursor = rows[next];
        else selection.choose(rows, rows[next], e.shiftKey);
        this.paint();
      }
    } else if (mod && e.key !== "Backspace") return;
    else if ((e.key === "ArrowRight" || e.key === "ArrowLeft") && !this.results &&
      selection.cursor && selected.length <= 1) {
      const item = selection.cursor, right = e.key === "ArrowRight";
      if (folder(item) && this.expanded.has(item) !== right) this.toggle(item);
      else if (right && !folder(item)) void this.enter(item);
      else {
        const target = right ? rows[index + 1] : item.parent;
        if (target && (right ? target.parent === item : target !== this.parentFolder)) {
          selection.choose(rows, target);
          this.paint();
        } else if (!right) this.up();
      }
    } else if (e.key === "Enter" || e.key === "ArrowRight") {
      if (selection.cursor && selected.length <= 1) void this.enter(selection.cursor);
    } else if (e.key === "Escape") {
      if (this.preview.hasChildNodes()) this.hidePreview();
      else if (selected.length > 1) { selection.reset(); this.paint(); }
      else if (!this.finder.hidden) this.closeSearch();
      else this.back();
    } else if (e.key === "ArrowLeft" || (!mod && e.key === "Backspace")) this.up();
    else if (e.key === " " && selection.cursor) {
      if (this.preview.hasChildNodes()) this.hidePreview();
      else void this.showPreview(selection.cursor);
    } else if (e.key === "F2") {
      if (!e.repeat && selected.length === 1) this.rename(selected[0]);
    } else if (e.key === "Delete" || (mod && e.key === "Backspace")) {
      if (!e.repeat && selected.length) this.dialog(trashDialog(this.ctx, selected, this.submit));
    } else return;
    e.preventDefault();
    e.stopPropagation();
  }

  private popup(e: MouseEvent, build: (menu: Menu) => void) {
    e.preventDefault();
    e.stopPropagation();
    this.menu?.hide();
    const menu = this.menu = new Menu();
    menu.setUseNativeMenu(false);
    menu.onHide(() => { if (this.menu === menu) this.menu = undefined; });
    build(menu);
    menu.showAtMouseEvent(e);
  }

  private jump(target: TFolder) {
    if (!this.active || !current(this.ctx, target)) return;
    const chain = ancestorsOf(this.parentFolder);
    const at = chain.indexOf(target);
    if (at < 0) return;
    if (target === this.parentFolder) {
      if (this.results) this.restore();
    } else {
      const previous = this.history.map(place => place.parent).lastIndexOf(target);
      if (previous >= 0) {
        const [place] = this.history.splice(previous);
        this.go(target, { ...place, remember: false });
      } else {
        // 从树中跨级聚焦时，中间目录可能从未单独打开过。
        this.history = this.history.filter(place => chain.slice(0, at).includes(place.parent));
        this.go(target, { cursor: chain[at + 1], expanded: new Set(this.expanded), remember: false });
      }
    }
    this.focusList();
  }

  private ancestors(e: MouseEvent) {
    const parent = this.parentFolder, path = parent.path;
    this.popup(e, menu => {
      for (const ancestor of ancestorsOf(parent)) {
        menu.addItem(i => i.setTitle(ancestor.isRoot() ? this.app.vault.getName() : ancestor.name)
          .setIcon(ancestor.isRoot() ? NAV_ICON : "folder").onClick(() => this.jump(ancestor)));
      }
      if (e.type === "contextmenu") pathActions(this.ctx, menu, [parent], () =>
        this.active && parent === this.parentFolder && current(this.ctx, parent, path), this.list.ownerDocument);
    });
  }

  private options(e: MouseEvent) {
    const parent = this.parentFolder;
    const manual = !!this.app.loadLocalStorage(this.orderKey());
    this.popup(e, menu => {
      menu.addItem(i => i.setTitle("最近打开").setIcon("history").onClick(() => this.query(true)));
      menu.addItem(i => i.setTitle("定位当前文件").setIcon("locate").onClick(() => {
        const file = this.app.workspace.getActiveFile();
        if (!file || !this.locate(file)) new Notice("当前文件不可定位。");
      }));
      menu.addItem(i => i.setTitle("自动跟随").setChecked(this.followOn)
        .onClick(() => this.preference("navigationFollow", !this.followOn)));
      menu.addSeparator();
      for (const sort of Object.keys(sorts) as Sort[]) menu.addItem(i => i.setTitle(sorts[sort])
        .setChecked(!manual && sort === this.sort).onClick(() => this.preference("navigationSort", sort, parent)));
    });
  }

  private async preference(key: string, value: unknown, reset?: TFolder) {
    const scope = this.owner();
    if (!scope?.active || !this.active) return;
    try {
      await this.ctx.guard.run("navigation", scope, async () => {
        if (!this.active || (reset && (!current(this.ctx, reset) || reset !== this.parentFolder))) return;
        await this.ctx.config.saveOption(key, value);
        if (this.active && reset && reset === this.parentFolder) this.app.saveLocalStorage(this.orderKey(), null);
      });
      if (this.active) this.refresh();
    } catch (error) { this.failed(error); }
  }

  private createMenu(e: MouseEvent, parent: TFolder) {
    this.popup(e, menu => this.createItems(menu, parent));
  }

  private createItems(menu: Menu, parent: TFolder) {
    const path = parent.path;
    const run = (kind: "note" | "folder") => {
      if (this.active && current(this.ctx, parent, path)) this.dialog(nameDialog(this.ctx, parent, kind, this.submit));
    };
    menu.addItem(i => i.setTitle("新建笔记").setIcon("file-plus").onClick(() => run("note")));
    menu.addItem(i => i.setTitle("新建文件夹").setIcon("folder-plus").onClick(() => run("folder")));
  }

  private itemMenu(e: MouseEvent, items: Item[]) {
    const item = items[0];
    const snapshot = items.map(capture);
    const valid = () => this.active && snapshot.every(s => current(this.ctx, s.item, s.path));
    this.popup(e, menu => {
      if (items.length === 1) {
        if (folder(item)) this.createItems(menu, item);
        if (markdown(item) && publicItem(this.ctx, item)) menu.addItem(i => i.setTitle("预览").setIcon("eye")
          .onClick(() => { if (valid()) void this.showPreview(item); }));
        if (this.results) menu.addItem(i => i.setTitle("在目录中定位").setIcon("locate")
          .onClick(() => { if (valid()) this.locate(item); }));
      }
      pathActions(this.ctx, menu, items, valid, this.list.ownerDocument);
      menu.addSeparator();
      if (items.length === 1) {
        menu.addItem(i => i.setTitle("重命名").setIcon("pencil").onClick(() => { if (valid()) this.rename(item); }));
      }
      menu.addItem(i => i.setTitle("移动到…").setIcon("folder-input")
        .onClick(() => { if (valid()) this.dialog(new MoveDialog(this.ctx, items, this.submit)); }));
      menu.addItem(i => i.setTitle("移入回收站…").setIcon("trash-2").setWarning(true)
        .onClick(() => { if (valid()) this.dialog(trashDialog(this.ctx, items, this.submit)); }));
      if (items.length === 1) fileActions(this.ctx, menu, item, valid);
    });
  }

  private rename(item: Item) {
    if (item.parent && current(this.ctx, item))
      this.dialog(nameDialog(this.ctx, item.parent, "rename", this.submit, item));
  }

  private dialog(modal: Modal) {
    if (!this.active) return;
    this.modal?.close();
    this.modal = modal;
    const close = modal.onClose.bind(modal);
    modal.onClose = () => {
      if (this.modal === modal) this.modal = undefined;
      close();
    };
    modal.open();
  }

  private failed(error: unknown) {
    if (this.active) new Notice(error instanceof VaultBusy ? error.message : "操作未能确认，请检查文件和中断记录。");
  }

  private submit = async (change: Change) => {
    const generation = this.generation, view = this;
    const lifetime = { get active() { return view.active && generation === view.generation; } };
    if (!lifetime.active) return;
    try {
      const result = await changeFiles(this.ctx, lifetime, change);
      if (!lifetime.active) return;
      if ("error" in result) { new Notice(result.error); return; }
      this.refresh();
      const first = result.changed[0];
      if (first && current(this.ctx, first) && !this.results && this.listing.has(first)) {
        this.selection.choose(this.rows, first);
        this.paint();
        if (change.kind === "note") void this.enter(first);
      }
    } catch (error) { this.failed(error); }
  };

  private highlight(row?: HTMLElement, where?: Position) {
    if (this.dragTarget && this.dragTarget !== row) delete this.dragTarget.dataset.airDrop;
    if (row && where) row.dataset.airDrop = where;
    this.dragTarget = row;
  }

  private endDrag() {
    this.stopPointer?.();
    this.stopPointer = undefined;
    this.highlight();
    for (const s of this.drag?.sources ?? []) this.listing.get(s.item)?.removeAttribute("data-air-dragging");
    this.drag = undefined;
    if (this.refreshPending) { this.refreshPending = false; this.refresh(); }
  }

  private startDrag(item:Item) {
    this.firstClick = undefined;
    if (!this.selection.items.has(item)) this.selection.choose(this.rows, item);
    this.paint(false);
    const sources = [...this.selection.items].map(capture);
    this.drag = {parent:this.parentFolder, sources};
    for (const s of sources) this.listing.get(s.item)?.setAttribute("data-air-dragging", "true");
  }

  private position(row:HTMLElement, y:number): Position|undefined {
    const item = this.rowItems.get(row);
    if (!item || !this.drag || this.results || this.listing.get(item)!==row || !current(this.ctx,item,row.title) ||
      this.drag.sources.some(s => s.item === item)) return;
    const bounds = row.getBoundingClientRect(), part = (y - bounds.top) / bounds.height;
    if (folder(item) && part > 0.25 && part < 0.75) {
      if (this.drag.sources.some(s=>item.path.startsWith(s.path + "/") || s.item.parent===item)) return;
      return "into";
    }
    if (this.drag.sources.some(s => s.item.parent !== item.parent)) return;
    return part < 0.5 ? "before" : "after";
  }

  private dropOn(row:HTMLElement, where:Position) {
    const item=this.rowItems.get(row), drag=this.drag;
    this.endDrag();
    if (!drag || !item || !this.active || !current(this.ctx,item,row.title) || drag.parent!==this.parentFolder ||
        !drag.sources.every(s=>current(this.ctx,s.item,s.path))) return;
    if (where==="into" && folder(item)) {
      void this.submit({kind:"move",sources:drag.sources,parent:capture(item)});
    } else void this.order(drag,item,where==="after");
  }

  private dragHandlers(row: HTMLElement, item: Item, valid: () => boolean) {
    row.onpointerdown = e => {
      if (e.button !== 0 || !e.isPrimary) return;
      if (this.drag || this.stopPointer) this.endDrag();
      if ((e.target as Element).closest("button")) { row.draggable = false; return; }
      row.draggable = !this.results;
      const send=exporter(this.app);
      if (!send || !e.isTrusted || e.pointerType!=="mouse" || e.altKey || e.metaKey || e.ctrlKey || e.shiftKey ||
          !valid() || !publicItem(this.ctx,item) ||
          (this.selection.items.size>1 && this.selection.items.has(item))) return;
      this.stopPointer=trackPointer(e,row,this.list,{
        start:()=>{
          if(!valid() || this.listing.get(item)!==row) return false;
          this.suppressClick=true;
          this.startDrag(item);
          return true;
        },
        hover:(target,y)=>{
          const where=target && this.position(target,y);
          if (target && where) this.highlight(target,where);
          else this.highlight();
        },
        drop:(target,y)=>{
          const where=this.position(target,y);
          if (where) this.dropOn(target,where);
          else this.endDrag();
        },
        outside:()=>{
          if (valid() && publicItem(this.ctx,item) && exporter(this.app)===send) send(item);
        },
        end:()=>this.endDrag(),
      });
    };
    // 修饰键、多选或跨应用功能关闭时仍保留原本的 HTML 库内拖放。
    row.ondragstart = e => {
      if (this.suppressClick || this.stopPointer || this.results || !valid() || !e.dataTransfer) { e.preventDefault(); return; }
      e.stopPropagation();
      this.startDrag(item);
      e.dataTransfer.effectAllowed = "move";
      e.dataTransfer.setData(dragType, "move");
    };
    row.ondragend = () => this.endDrag();
    row.ondragover = e => {
      if (!e.dataTransfer?.types.includes(dragType)) return;
      const where = this.position(row,e.clientY);
      if (!where) { this.highlight(); return; }
      e.preventDefault();
      e.stopPropagation();
      this.highlight(row,where);
    };
    row.ondragleave = () => { if(this.dragTarget===row) this.highlight(); };
    row.ondrop = e => {
      if (!e.dataTransfer?.types.includes(dragType)) return;
      const where=this.position(row,e.clientY);
      if (!where) return;
      e.preventDefault();
      e.stopPropagation();
      this.dropOn(row,where);
    };
  }

  private async order(drag: Drag, target: Item, after: boolean) {
    const scope = this.owner(), parent = target.parent, path = target.path;
    if (!scope?.active || !parent) return;
    try {
      await this.ctx.guard.run("navigation", scope, async () => {
        if (!this.active || this.results || this.parentFolder !== drag.parent || target.parent !== parent ||
          !current(this.ctx, target, path) || !current(this.ctx, parent) ||
          !drag.sources.every(s => s.item.parent === parent && current(this.ctx, s.item, s.path))) return;
        const siblings = this.rows.filter(e => e.parent === parent);
        if (!siblings.every(e => current(this.ctx, e))) return;
        const order = reorder(siblings, drag.sources.map(s => s.item), target, after);
        if (order) this.app.saveLocalStorage(this.orderKey(parent), order);
      });
      if (this.active) this.refresh();
    } catch (error) { this.failed(error); }
  }
}
