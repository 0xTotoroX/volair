// [INPUT] Obsidian 布局、插件生命周期和存储的最小替身。
// [OUTPUT] 验证功能切换、启动、配置兼容、标签复用与故障清理。
// [POS] bun test air/obsidian.test.ts
// [PROTOCOL] 与 obsidian-plugin.ts 和 obsidian/ 一起维护。
import { expect, mock, test } from "bun:test";
import { AirConfig, type Options } from "./src/obsidian/config";
import { defaultExtensions, language, parseExtensions, readerOptions, tokenRanges } from "./src/obsidian/code-format";
import type { Feature } from "./src/obsidian/features";

class Host {
  events: (() => void)[] = [];
  children = new Set<Host>();
  constructor(public app: any, public manifest: any) {}
  register(off: () => void) { this.events.push(off); }
  registerEvent(off: () => void) { this.register(off); }
  addChild(child: Host) { this.children.add(child); return child; }
  removeChild(child: Host) { this.children.delete(child); child.unload(); }
  unload() {
    for (const child of this.children) this.removeChild(child);
    while (this.events.length) this.events.pop()!();
  }
  addRibbonIcon(_icon: string, title: string) {
    const buttons = this.app.buttons;
    if (buttons.has(title)) throw Error("重复按钮");
    buttons.add(title);
    this.register(() => buttons.delete(title));
  }
  addCommand(c: { id: string; callback: () => Promise<void> }) {
    const commands = this.app.commands;
    if (commands.has(c.id)) throw Error("重复命令");
    commands.set(c.id, c.callback);
    this.register(() => commands.delete(c.id));
  }
  registerView(type: string, create: (leaf: unknown) => { typeAtConstruction: string }) {
    expect(create({ app: this.app }).typeAtConstruction).toEqual(type);
  }
  registerExtensions(extensions: string[], type: string) {
    const registry = this.app.extensions;
    if (extensions.some(key => registry.has(key))) throw Error("扩展名已被占用");
    extensions.forEach(key => registry.set(key, type));
    this.register(() => extensions.forEach(key => registry.delete(key)));
  }
  addSettingTab(tab: unknown) { this.app.settingsTab = tab; }
}

mock.module("@codemirror/state", () => ({ EditorState: class {}, StateEffect: class {}, StateField: class {} }));
mock.module("@codemirror/view", () => ({
  ViewPlugin: { define: (create: unknown) => create }, EditorView: class {}, WidgetType: class {}, Decoration: class {}, lineNumbers() {},
}));
const icons = new Map<string, string>();
mock.module("obsidian", () => ({
  addIcon: (name: string, svg: string) => icons.set(name, svg),
  removeIcon: (name: string) => icons.delete(name),
  Plugin: Host, PluginSettingTab: class {}, Setting: class {}, FuzzySuggestModal: class {},
  Scope: class {}, Menu: class {}, SuggestModal: class {},
  MarkdownView: class {}, Modal: class {
    constructor(public app: any) {}
    open() { this.app.modal = this; }
  },
  ItemView: class { constructor(leaf: any) { this.app = leaf.app; } app: any; typeAtConstruction = (this as any).getViewType(); },
  FileView: class { typeAtConstruction = (this as any).getViewType(); },
  loadPrism: async () => ({}),
  FileSystemAdapter: class {}, Notice: class {},
  TFile: class {}, TFolder: class {}, getIcon() {}, setIcon() {}, htmlToMarkdown: (s: string) => s,
  parseYaml: (s: string) => Bun.YAML.parse(s),
}));
const { default: Air } = await import("./src/obsidian-plugin");
const { Features } = await import("./src/obsidian/features");
const { runShortcut, shortcutList, replacedImageMenu } = await import("./src/obsidian/shortcuts");
const { revealGraph } = await import("./src/obsidian/orbit-view");

test("星轨优先复用现有图谱，无图谱时调用原生命令，禁用时不强制启用", async () => {
  const leaf = { type: "graph" };
  const open = mock(() => false);
  const reveal = mock(async () => {});
  const focus = mock(() => {});
  const workspace = { getLeavesOfType: () => [leaf], revealLeaf: reveal, setActiveLeaf: focus };
  const app = { workspace, commands: { executeCommandById: open } } as any;
  await revealGraph(app);
  expect(reveal).toHaveBeenCalledWith(leaf);
  expect(focus).toHaveBeenCalledWith(leaf, { focus: true });
  expect(open).not.toHaveBeenCalled();
  workspace.getLeavesOfType = () => [];
  await revealGraph(app);
  expect(open).toHaveBeenCalledWith("graph:open");
});

test("右键图床命令须命中正确笔记，目标不符或插件缺失不执行", async () => {
  const id = "obsidian-image-auto-upload-plugin:Upload all images";
  const file = { extension: "md" } as any;
  let active: any = null;
  const execute = mock(() => true);
  const host = {
    commands: { commands: { [id]: {} }, executeCommandById: execute },
    workspace: {
      getActiveViewOfType: () => ({ file: active }), getActiveFile: () => active,
      getLeavesOfType: () => [], getLeaf: () => ({ openFile() {} }),
    },
  } as any;
  expect(await runShortcut(host, "missing", file)).toBeFalse();
  expect(await runShortcut(host, id, file)).toBeFalse();
  expect(execute).not.toHaveBeenCalled();
  active = file;
  expect(await runShortcut(host, id, file)).toBeTrue();
  expect(execute).toHaveBeenCalledWith(id);
  expect(shortcutList([{ id: "invalid", at: "other" }, null])).toEqual([]);
});

async function load(original: Options, layoutReady = false, current = "markdown") {
  const root = {};
  function createTab(type: string) {
    const leaf = {
      type, view: {}, getRoot: () => root,
      async setViewState(state: { type: string }) { leaf.type = state.type; },
    };
    return leaf;
  }
  const tabs = [createTab(current)];
  let active = tabs[0];
  const ready: (() => void)[] = [];
  const listeners = new Set<Function>();
  const commands = new Map<string, () => Promise<void>>();
  const buttons = new Set<string>();
  const workspace = {
    layoutReady,
    onLayoutReady(callback: () => void) { if (this.layoutReady) callback(); else ready.push(callback); },
    iterateAllLeaves(visit: (tab: unknown) => void) { tabs.forEach(visit); },
    getLeavesOfType(type: string) { return tabs.filter(t => t.type === type); },
    getMostRecentLeaf: () => active,
    getLeaf(mode: string) {
      expect(mode).toEqual("tab");
      const leaf = createTab("empty");
      tabs.push(leaf);
      return leaf;
    },
    revealLeaf() {}, setActiveLeaf(tab: typeof active) { active = tab; },
    on(_event: string, fn: Function) { listeners.add(fn); return () => listeners.delete(fn); },
  };
  let data = structuredClone(original);
  const host = { workspace, commands, buttons, settingsTab: null as any, vault: { getRoot: () => root, on: () => () => {} },
    extensions: new Map([["md", "markdown"], ["pdf", "pdf"]]), modal: null as any };
  const plugin = Object.assign(new Air(host as any, { id: "air-library" } as any), {
    async loadData() { return structuredClone(data); },
    async saveData(value: Options) { data = structuredClone(value); },
  });
  await plugin.onload();
  workspace.layoutReady = true;
  ready.forEach(fn => fn());
  await Bun.sleep(0);
  const features: InstanceType<typeof Features> = host.settingsTab.features;
  const toggle = (id: string, on: boolean) => features.set(features.items.find(f => f.id === id)!, on);
  return { tabs: () => tabs.map(t => t.type), active: () => active.type, commands,
    get ribbon() { return [...buttons]; }, plugin, listeners, toggle, data: () => data, host, features };
}

test("大纲仅略去开头唯一且与篇名匹配的一级标题，保留原章节及位置", async () => {
  const app = await load({ other: 42 }, true, "outline");
  const leaf = app.host.workspace.getLeavesOfType("outline")[0];
  const file = { basename: "示例", extension: "md" };
  const title = { level: 1, heading: "示例" }, section = { level: 2, heading: "第一节" };
  const child = { level: 3, heading: "详情" };
  let rows = [title, section, child], property: unknown;
  Object.assign(app.host, { metadataCache: { getFileCache: (f: unknown) => {
    expect(f).toBe(file);
    return { frontmatter: { title: property } };
  } } });
  const original = () => rows;
  const view = { app: app.host, file, getHeadings: original, update: mock(() => {}), requestUpdate: mock(() => {}) };
  let rename: (file: unknown) => void = () => {};
  Object.assign(app.host.vault, { on(event: string, run: typeof rename) {
    if (event === "rename") rename = run;
    return () => { rename = () => {}; };
  } });
  leaf.view = view;
  expect(app.features.items.find(f => f.id === "hideOutlineTitle")?.defaultOn).toBeFalsy();
  await app.toggle("hideOutlineTitle", true);
  expect(app.data()).toEqual({ other: 42, hideOutlineTitle: true });
  expect(view.update).toHaveBeenCalledTimes(1);
  expect(view.getHeadings()).toEqual([section, child]);
  expect(view.getHeadings()[0]).toBe(section);
  expect(rows.length).toBe(3);
  file.basename = "另一文件";
  rename({ ...file });
  rename(file);
  expect(view.requestUpdate).toHaveBeenCalledTimes(1);
  expect(view.update).toHaveBeenCalledTimes(1);
  expect(view.getHeadings()).toBe(rows);
  property = ["示例"];
  expect(view.getHeadings()).toBe(rows);
  property = " 示例 ";
  expect(view.getHeadings()).toEqual([section, child]);
  for (rows of [[], [title], [section, child], [section, title, child], [title, section, title]]) {
    expect(view.getHeadings()).toBe(rows);
  }
  rows = [title, section];
  await app.toggle("hideOutlineTitle", false);
  expect(view.getHeadings).toBe(original);
  expect(view.update).toHaveBeenCalledTimes(2);
  rename(file);
  expect(view.requestUpdate).toHaveBeenCalledTimes(1);
  expect(app.data()).toEqual({ other: 42 });
  app.plugin.unload();
});

test("大纲延迟加载、重开与卸载只影响当前实例，并保留其他插件的包装", async () => {
  const app = await load({ hideOutlineTitle: true }, false, "outline");
  Object.assign(app.host, { metadataCache: { getFileCache: () => null } });
  const leaf = app.host.workspace.getLeavesOfType("outline")[0];
  const rows = [{ level: 1, heading: "标题" }, { level: 2, heading: "章节" }];
  class Outline {
    app = app.host;
    file = { basename: "标题", extension: "md" };
    getHeadings() { return rows; }
    update = mock(() => {});
    requestUpdate() {}
  }
  const first = new Outline(), second = new Outline();
  const refresh = () => { for (const fn of app.listeners) fn(); };
  leaf.view = first;
  refresh();
  refresh();
  expect(first.update).toHaveBeenCalledTimes(1);
  expect(first.getHeadings()).toEqual([rows[1]]);
  expect(second.getHeadings()).toBe(rows);
  leaf.view = second;
  refresh();
  expect(Object.hasOwn(first, "getHeadings")).toBeFalse();
  expect(second.getHeadings()).toEqual([rows[1]]);
  const previous = second.getHeadings.bind(second);
  const later = () => previous();
  second.getHeadings = later;
  app.plugin.unload();
  expect(second.getHeadings).toBe(later);
  expect(second.getHeadings()).toBe(rows);
  expect(app.listeners.size).toBe(0);
});

test("代码预览默认只读，旧库须主动启用，19 种扩展名可重复注册和释放", async () => {
  const app = await load({ selectionToolbar: false });
  const registry = app.host.extensions;
  const extensions = parseExtensions(defaultExtensions);
  expect(extensions).toHaveLength(19);
  expect(registry.size).toBe(2);
  for (const value of [true, false, true]) {
    await app.toggle("codeReader", value);
    expect(registry.size).toBe(value ? 21 : 2);
    expect(extensions.every(key => registry.get(key) === "air-code")).toBe(value);
    expect(registry.get("md")).toBe("markdown");
  }
  app.plugin.unload();
  expect(registry.size).toBe(2);
});

test("代码预览不抢占其他视图，扩展名冲突和保存失败均恢复原关联", async () => {
  const app = await load({ codeReader: true, codeOptions: { extensions: "py,pdf" } });
  const registry = app.host.extensions;
  app.features.items.find(item => item.id === "codeReader")!.configure!();
  const save = (extensions: string) => app.host.modal.save({ extensions, showLineNumbers: false });
  expect(registry.get("pdf")).toBe("pdf");
  await expect(save("pdf")).rejects.toThrow();
  expect(registry.get("py")).toBe("air-code");
  await save("js,json");
  expect(registry.has("py")).toBeFalse();
  expect(registry.get("json")).toBe("air-code");
  app.plugin.saveData = async () => { throw Error("写入失败"); };
  await expect(save("txt")).rejects.toThrow();
  expect(registry.get("js")).toBe("air-code");
  expect(registry.has("txt")).toBeFalse();
  expect(app.data().codeOptions).toEqual({ extensions: "js,json", showLineNumbers: false });
  app.plugin.unload();
  expect(registry.get("pdf")).toBe("pdf");
});

test("扩展名清理、笔记保护与行号配置", () => {
  expect(parseExtensions(" .Py,py MJS，jsonl  ")).toEqual(["py", "mjs", "jsonl"]);
  for (const input of ["md", ".MD js", "base", "canvas", "*", "../js", "__proto__", "constructor", "", "a.b"]) {
    expect(parseExtensions(input)).toEqual([]);
  }
  expect(readerOptions(undefined).showLineNumbers).toBeTrue();
  expect(readerOptions({ showLineNumbers: false }).showLineNumbers).toBeFalse();
});

test("语言别名与嵌套语法标记保留中文、表情及换行偏移", () => {
  expect(["py", "sh", "mjs", "ndjson", "txt"].map(language)).toEqual(["python", "bash", "javascript", "json", "txt"]);
  const ranges: unknown[] = [];
  const length = tokenRanges(["文🌿\n", { type: "tag", content: ["<", { type: "name", content: "a" }, ">"] }],
    (...args) => ranges.push(args));
  expect(ranges).toEqual([["name", 5, 6], ["tag", 4, 7]]);
  expect(length).toBe(7);
});

test("启动打开首页，保留恢复的笔记，重复打开只聚焦原标签", async () => {
  const app = await load({ homeOnStartup: true });
  expect(app.active()).toBe("air-library");
  await app.commands.get("open-library")!();
  expect(app.tabs()).toEqual(["markdown", "air-library"]);
});

test("启动优先复用空白页或已有首页", async () => {
  for (const type of ["empty", "air-library"]) {
    const app = await load({ homeOnStartup: true }, false, type);
    expect(app.tabs()).toEqual(["air-library"]);
  }
});

test("没有开启首页或热重载时不改变当前笔记", async () => {
  expect((await load({})).tabs()).toEqual(["markdown"]);
  expect((await load({ homeOnStartup: true }, true)).tabs()).toEqual(["markdown"]);
});

test("仅注册选中的站点，重复点击和切换复用各自标签", async () => {
  const app = await load({ webShortcuts: ["mubu", "mubu", "cubox", "unknown"] });
  expect(app.ribbon).toEqual(["打开 Air", "打开幕布网页", "打开 Cubox 网页"]);
  expect(app.tabs()).toEqual(["markdown"]);
  const mubu = app.commands.get("open-mubu")!;
  await Promise.all([mubu(), mubu()]);
  await app.commands.get("open-cubox")!();
  expect(app.active()).toBe("air-web-cubox");
  await mubu();
  expect(app.active()).toBe("air-web-mubu");
  expect(app.tabs()).toEqual(["markdown", "air-web-mubu", "air-web-cubox"]);
  expect((await load({})).ribbon).toEqual(["打开 Air"]);
});

test("反复启停入口不会叠加命令、按钮或标签监听", async () => {
  const app = await load({ webShortcuts: ["mubu", "cubox"] });
  await app.commands.get("open-mubu")!();
  for (let i = 0; i < 4; i++) {
    await app.toggle("mubu", false);
    await app.toggle("homeOnNewTab", false);
    expect(app.listeners.size).toBe(0);
    expect(app.commands.has("open-mubu")).toBeFalse();
    expect(app.commands.has("open-cubox")).toBeTrue();
    expect(app.tabs()).toEqual(["markdown", "air-web-mubu"]);
    await app.toggle("mubu", true);
    await app.toggle("homeOnNewTab", true);
    expect(app.listeners.size).toBe(1);
    expect(app.ribbon.length).toBe(3);
  }
  await app.toggle("homeEntry", false);
  expect(app.commands.has("open-library")).toBeFalse();
  app.plugin.unload();
  expect([app.listeners.size, app.commands.size, app.ribbon.length]).toEqual([0, 0, 0]);
});

test("开启启动项不抢焦点，下次启动才进入首页，保留旧配置与未知站点", async () => {
  const old = { roomOrder: ["B","A"], roomDetails: { C: true }, webShortcuts: ["other"] };
  const app = await load(old);
  await app.toggle("homeOnStartup", true);
  await app.toggle("cubox", true);
  expect(app.active()).toBe("markdown");
  expect(app.data()).toEqual({ ...old, homeOnStartup: true, webShortcuts: ["other", "cubox"] });
  expect((await load(app.data())).active()).toBe("air-library");
});

test("房间顺序与偏好并发写入互不覆盖，写入失败后仍可继续", async () => {
  let disk: Options = { extra: 42 };
  let fail = true;
  const store = new AirConfig({
    loadData: async () => structuredClone(disk),
    saveData: async d => {
      if (fail) { fail = false; throw Error("模拟写入失败"); }
      disk = structuredClone(d);
    },
  });
  await store.load();
  await expect(store.saveOrder(() => ["X"])).rejects.toThrow();
  expect(store.order).toEqual([]);
  await Promise.all([store.saveOrder(() => ["B","A"]), store.saveSwitch({ id: "homeOnStartup" }, true)]);
  expect(disk).toEqual({ roomOrder: ["B","A"], homeOnStartup: true, extra: 42 });
});

test("开关写入失败时回退运行状态，不影响其他入口", async () => {
  const app = await load({ webShortcuts: ["mubu"] });
  app.plugin.saveData = async () => { throw Error("磁盘不可写"); };
  await expect(app.toggle("cubox", true)).rejects.toThrow();
  await expect(app.toggle("mubu", false)).rejects.toThrow();
  expect(app.ribbon).toEqual(["打开 Air", "打开幕布网页"]);
  expect(app.data()).toEqual({ webShortcuts: ["mubu"] });
});

test("某个模块启动失败时回收其资源，其他模块完好", async () => {
  const app = await load({});
  const config = new AirConfig(app.plugin);
  const failed: Feature = {
    id: "bad", icon: "house", label: "故障测试", group: "测试", defaultOn: true,
    start(scope) { scope.action("broken", "故障", () => {}, "house"); throw Error("预期的测试错误"); },
  };
  const healthy: Feature = { ...failed, id: "ok", start: scope => scope.action("ok", "成功", () => {}) };
  const features = new Features(app.plugin, config, [failed, healthy]);
  const warn = console.warn;
  try {
    console.warn = () => {};
    await features.start(false);
  } finally { console.warn = warn; }
  expect(features.enabled(failed)).toBeFalse();
  expect(app.commands.has("broken")).toBeFalse();
  expect(app.ribbon).toEqual(["打开 Air"]);
  expect(app.commands.has("ok")).toBeTrue();
});

test("文件菜单随图片模块实际命令切换，旧快捷项原样保留", () => {
  const old = ["Upload", "Download"].map(verb => "obsidian-image-auto-upload-plugin:" + verb + " all images");
  const registry = { "air-library:image-upload": {}, "air-library:image-download": {} } as any;
  expect(old.map(id => replacedImageMenu(id, registry))).toEqual([true, true]);
  delete registry["air-library:image-upload"];
  expect(old.map(id => replacedImageMenu(id, registry))).toEqual([false, true]);
  expect(replacedImageMenu("other", registry)).toBeFalse();
});

test("隐私配置同轮每项只读一次，路径大小写、组合字符和上级排除均受保护",async()=>{
  const {library}=await import("./src/obsidian/library");
  const app=await load({});
  const read=mock((key:string)=>key==="air-library:orbit-exclusions"?"Docs/Café":["C 个人空间"]);
  Object.assign(app.host,{loadLocalStorage:read,metadataCache:{isUserIgnored:(p:string)=>p==="quiet/"}});
  const ctx=library({...app.plugin, app:app.host, addCommand(){} } as any, {} as any);
  expect(ctx.privacy("docs/Cafe\u0301/A.md")).toBe("ignored");
  expect(ctx.privacy("docs/Café2/A.md")).toBe("normal");
  expect(ctx.privacy("quiet/B.md")).toBe("ignored");
  expect(ctx.privacy("个人空间/手记.md")).toBe("private");
  expect(ctx.privacy("C 个人空间",true)).toBe("normal");
  expect(ctx.privacy("C 个人空间/旅行/照片.png")).toBe("normal");
  expect(ctx.privacy("C 个人空间/账号/记录.md")).toBe("private");
  expect(read).toHaveBeenCalledTimes(2);
  await Promise.resolve();
  ctx.privacy("C.md");expect(read).toHaveBeenCalledTimes(4);
});

test("编辑器核对保留换行，读盘时移走文件需等待，局部检查跳过无关输入",async()=>{
  const {library}=await import("./src/obsidian/library");
  const {MarkdownView}=await import("obsidian");
  const file={path:"A.md"};
  let text="A\n";
  const view=Object.assign(Object.create(MarkdownView.prototype),{file,editor:{getValue:()=>text},getMode:()=>"source"});
  const vault={read:async()=>"A\r\n",getFileByPath:()=>file};
  const ctx=library({app:{workspace:{getLeavesOfType:()=>[{view}]},vault},addCommand(){}} as any,{} as any);
  expect(await ctx.editorsClean()).toBeTrue();
  text="edited";
  expect(await ctx.editorsClean()).toBeFalse();
  expect(await ctx.editorsClean(new Set(["B.md"]))).toBeTrue();
  vault.read=async()=>{throw Error("ENOENT")};
  expect(await ctx.editorsClean()).toBeFalse();
  text="A\n";vault.read=async()=>{file.path="B.md";return text};
  expect(await ctx.editorsClean()).toBeFalse();
});

test("普通目录设置限本库，隐藏路径优先，关闭后撤回普通分类", async () => {
  const { library } = await import("./src/obsidian/library");
  const { ordinaryRoots } = await import("./src/obsidian/orbit-index");
  const make = (initial: unknown) => {
    let saved = initial;
    const app = {
      loadLocalStorage(key: string) {
        if (key === "air-library:orbit-exclusions") return "C 个人空间/隐藏";
        return saved;
      },
      metadataCache: { isUserIgnored: (path: string) => path === "C 个人空间/排除/" },
    };
    return { app, ctx: library({app,addCommand(){}} as any, {} as any), reset(){saved = [];} };
  };
  const a=make(["C 个人空间","账号","C 个人空间/家庭健康",false]), b=make(null);
  expect(ordinaryRoots(a.app as any)).toEqual(["C 个人空间"]);
  expect(a.ctx.privacy("C 个人空间/样本.md")).toBe("normal");
  expect(b.ctx.privacy("C 个人空间/样本.md")).toBe("private");
  expect(a.ctx.privacy("C 个人空间/隐藏/样本.md")).toBe("ignored");
  expect(a.ctx.privacy("C 个人空间/排除/样本.md")).toBe("ignored");
  expect(a.ctx.privacy("C 个人空间/家庭健康/样本.md")).toBe("private");
  a.reset();
  await Promise.resolve();
  expect(a.ctx.privacy("C 个人空间/样本.md")).toBe("private");
});

test("Git 设置与实际入口共用独立图标，关闭模块仍可见，卸载后清理", async () => {
  const app = await load({ sync: false });
  const feature = app.features.items.find(f => f.id === "sync")!;
  expect(app.features.enabled(feature)).toBeFalse();
  expect(feature.icon).toBe("air-library-git-sync");
  expect(icons.get(feature.icon)).toContain("currentColor");
  expect(icons.has("git-branch")).toBeFalse();
  app.plugin.unload();
  expect(icons.has(feature.icon)).toBeFalse();
});
