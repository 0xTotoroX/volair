// [INPUT] 真正的导航视图、内存菜单和最小键盘宿主。
// [OUTPUT] 侧栏重载与停用、菜单权限、键盘取消、预览刷新和文件打开回归。
// [POS] 模拟宿主仅注入本次内存构建，不污染其他 Bun 测试。
// [PROTOCOL] 保留实际事件与操作回调，不接触真实库或图床。
import { expect, test } from "bun:test";
import { provideActions } from "./src/obsidian/file-actions";

const build = await Bun.build({
  entrypoints: ["view", "index"].map(name => import.meta.dir + "/src/obsidian/navigation/" + name + ".ts"),
  target: "bun",
  banner: `const requestAnimationFrame = cb => queueMicrotask(cb), cancelAnimationFrame = () => {};
    const window = new EventTarget();`,
  plugins: [{
    name: "navigation-host",
    setup(builder) {
      builder.onResolve({ filter: /file-actions$/ }, () => ({
        path: import.meta.dir + "/src/obsidian/file-actions.ts", external: true,
      }));
      builder.onResolve({ filter: /^obsidian$/ }, () => ({ path: "host", namespace: "fixture" }));
      builder.onLoad({ filter: /.*/, namespace: "fixture" }, () => ({ loader: "js", contents: `
        export class ItemView {
          constructor(leaf) { this.leaf = leaf; this.app = leaf.app; this.contentEl = leaf.container; }
        }
        export class Scope { register(_mods, _key, fn) { this.handle = fn; } }
        export class Menu {
          items = [];
          addItem(build) {
            const item = { setTitle(t){this.title=t;return this},setIcon(){return this},
              setWarning(){return this},onClick(f){this.click=f;return this} };
            build(item);
            this.items.push(item);
            return this;
          }
          setUseNativeMenu() {} addSeparator() {} onHide(f) { this.cleanup=f; }
          showAtMouseEvent(event) { event.menu=this; }
          hide() { this.cleanup(); }
        }
        export class Modal {
          constructor(app) { this.contentEl=app.container; this.app=app; }
          open() { this.app.modal=this; this.onOpen?.(); }
          close() { this.app.modal=null; this.onClose(); }
          setTitle(title) { this.title=title; }
          onClose() {}
        }
        export class SuggestModal extends Modal {}
        export class Setting {
          constructor(el) { this.el=el; }
          addButton(fn) {
            const button={setButtonText(t){this.text=t;return this},setCta(){return this},
              setWarning(){return this},onClick(f){this.click=f;return this}};
            fn(button);
            this.el.buttons.push(button);
            return this;
          }
        }
        export class Notice {}
        export function setIcon(el,id) {el.icon = id;}
      ` }));
    },
  }],
});
if (!build.success) throw build.logs;
async function loadModule(name: string) {
  const output = build.outputs.find(o => o.path.endsWith("/" + name + ".js"))!;
  return import("data:text/javascript;base64," + Buffer.from(await output.arrayBuffer()).toString("base64"));
}
const { NavigationView } = await loadModule("view");
const { navigation } = await loadModule("index");

test("重载保留宿主的导航标签，主动停用才移除，迟到的打开请求不抢焦点", async () => {
  for (const enabled of [true, false]) {
    const removed: string[] = [], cleanup: (() => void)[] = [];
    let open!: () => Promise<void>, finish!: () => void, revealed = false;
    const pending = new Promise<void>(resolve => { finish = resolve; });
    const leaf = { setViewState: () => pending, getViewState: () => ({ type: "air-navigation" }),
      detach: () => removed.push("late") };
    const workspace = { on() {}, getLeavesOfType: () => [], getLeftLeaf: () => leaf,
      detachLeavesOfType: (type: string) => removed.push(type),
      revealLeaf: () => { revealed = true; } };
    const feature = navigation({ app: { workspace, vault: { on() {} } }, host: { registerView() {} },
      config: { enabled: () => enabled } });
    const scope = { active: true, registerEvent() {}, registerDomEvent() {},
      register(fn: () => void) { cleanup.push(fn); },
      action(id: string, _name: string, fn: () => Promise<void>) { if (id === "open-navigation") open = fn; } };
    feature.start(scope);
    const request = open();
    await Promise.resolve();
    scope.active = false;
    cleanup.reverse().forEach(fn => fn());
    finish();
    await request;
    expect(revealed).toBeFalse();
    expect(removed).toEqual(enabled ? [] : ["air-navigation", "late"]);
  }
});

class Element {
  ownerDocument = { activeElement: null };
  buttons: any[] = [];
  children: Element[] = [];
  classList = { add() {}, toggle() {} };
  style = { paddingBottom: "", setProperty() {} };
  parentElement?: Element;
  get nextElementSibling(): Element | undefined {
    const siblings = this.parentElement?.children ?? [];
    return siblings[siblings.indexOf(this)+1];
  }
  remove() {
    const siblings = this.parentElement!.children;
    siblings.splice(siblings.indexOf(this),1);
  }
  value = "";
  title = "";
  createEl(_tag: string, options?: any) {
    const el = new Element();
    el.title = options?.attr?.title ?? "";
    el.parentElement = this;
    this.children.push(el);
    return el;
  }
  createSpan() { return this.createEl("span"); }
  createDiv(options?: any) { return this.createEl("div", options); }
  replaceChildren() { this.children = []; }
  hasChildNodes() { return this.children.length > 0; }
  addClass() {} setAttribute() {} removeAttribute() {} scrollIntoView() {}
  focus() { (this as any).onfocus?.(); }
  blur() { (this as any).onblur?.(); }
  setSelectionRange() {}
  select() {}
}

async function setup() {
  const root: any = { path: "/", name: "", parent: null, children: [], isRoot: () => true };
  function add(name: string, directory = false) {
    const item = { path: name, name, parent: root, ...(directory ? { children: [], isRoot: () => false } :
      { extension: name.split(".").pop(), basename: name.split(".")[0], stat: { mtime: 1 } }) };
    root.children.push(item);
    return item;
  }
  const note = add("测试.md"), secret = add("私人.md"), dir = add("目录", true), office = add("文稿.docx");
  const calls: string[] = [], dispatch: string[] = [], opened: any[] = [], keys: any[] = [];
  const vault = { getRoot: () => root, getName: () => "测试库", getAllLoadedFiles: () => root.children, cachedRead: async () => "正文\r\n下一行",
    getAbstractFileByPath: (path: string) => root.children.find((e: any) => e.path === path) };
  const workspace: any = {
    getActiveFile: () => null, iterateAllLeaves() {}, setActiveLeaf() {},
    getLeaf() {
      return this.activeLeaf = {
        getViewState: () => ({ state: { file: opened.at(-1).file.path } }),
        openFile(file: any, options: any) { opened.push({ file, options }); },
      };
    },
  };
  const container = new Element();
  const app: any = { container, vault, workspace, loadLocalStorage() {},
    metadataCache: { getFileCache() {} }, keymap: { pushScope(k: any) { keys.push(k); }, popScope() { keys.pop(); } } };
  const ctx = { app, privacy: (path: string) => path === secret.path ? "private" : "normal",
    config: { option: (k: string) => k === "shortcuts" ? [
      { at: "file", name: "快捷操作", icon: "star", id: "custom:star" },
      { at: "file", name: "移除文件", icon: "trash", id: "app:delete-file" },
    ] : undefined },
    guard: { run() { calls.push("write"); } } };
  const life = { active: true };
  provideActions({app, active:true, register() {}} as any, file => {
    dispatch.push("file-menu:" + file.path + ":air-navigation");
    return ["上传或转存图片","下载图片","下载图片","快捷操作","添加命令"].map(name => ({
      id:name, name, icon:"star", run:()=>{calls.push(name);},
    }));
  });
  const view = new NavigationView({ app, container }, ctx, () => life);
  await view.onOpen();
  const menu = (item: any) => {
    const event: any = { preventDefault() {}, stopPropagation() {} };
    view.listing.get(item).oncontextmenu(event);
    return event.menu.items;
  };
  const press = (key: string, shiftKey = false) => keys.at(-1).handle({ key, shiftKey, target: view.list,
    preventDefault() { (this as any).defaultPrevented = true; }, stopPropagation() {} });
  return { view, app, note, secret, dir, office, press, menu, calls, dispatch, opened, keys };
}

test("文件菜单只转发单个普通文件，图床与快捷操作去重，原生文件管理不得混入", async () => {
  const { view, note, secret, dir, menu, calls, dispatch } = await setup();
  menu(secret);
  menu(dir);
  view.focusList();
  view.selection.items = new Set([note, secret]);
  menu(note);
  expect(dispatch).toEqual([]);
  view.selection.reset();
  const actions = menu(note);
  expect(dispatch).toEqual(["file-menu:测试.md:air-navigation"]);
  expect(actions.map((i: any) => i.title)).toEqual(["预览", "复制相对路径", "复制绝对路径", "重命名", "移动到…", "移入回收站…",
    "上传或转存图片", "下载图片", "快捷操作", "添加命令"]);
  actions.find((a:any)=>a.title==="上传或转存图片").click();
  actions.find((a:any)=>a.title==="快捷操作").click();
  note.path = "已移动.md";
  actions.find((a:any)=>a.title==="下载图片").click();
  expect(calls).toEqual(["上传或转存图片", "快捷操作"]);
  await view.onClose();
});

test("键盘 F2 与删除由导航接管，取消不写入，停用清理弹窗、键盘和迟到菜单", async () => {
  const { view, app, press, note, calls, keys, menu } = await setup();
  const actions = menu(note);
  view.focusList();
  expect(press("F2")).toBe(false);
  expect(app.modal.title).toBe("重命名");
  app.container.buttons[0].click();
  expect(app.modal).toBeNull();
  expect(press("Delete")).toBe(false);
  expect(app.modal.title).toContain("回收站");
  app.container.buttons.at(-2).click();
  expect(app.modal).toBeNull();
  press("F2");
  await view.onClose();
  actions.find((a:any)=>a.title==="上传或转存图片").click();
  expect(app.modal).toBeNull();
  expect(keys).toHaveLength(0);
  expect(calls).toEqual([]);
  expect(view.listing.size).toBe(0);
});

test("无关修改与焦点复查保留行节点和预览，当前笔记变更后撤下旧正文", async () => {
  const { view, note, office } = await setup();
  const row = view.listing.get(note);
  await view.showPreview(note);
  expect(view.modified(office)).toBe(false);
  view.refresh(true);
  expect(view.listing.get(note)).toBe(row);
  expect(view.preview.hasChildNodes()).toBe(true);
  view.modified(note);
  expect(view.preview.hasChildNodes()).toBe(false);
  await view.onClose();
});

test("激活延迟时 CRLF 首次及重试均用阅读模式，Office 阅读器只打开一次", async () => {
  const { view, note, office, opened } = await setup();
  await view.enter(note);
  expect(opened.map(e => e.options.state?.mode)).toEqual(["preview", "preview"]);
  await view.enter(office);
  expect(opened.filter(e => e.file === office)).toHaveLength(1);
  await view.onClose();
});

test("复用宿主延迟加载的标签时先挂载内容，再揭示与激活同一对象", async () => {
  const { view, app, note, opened } = await setup();
  const ws = app.workspace, calls: string[] = [];
  const leaf = {
    getRoot: () => ws.rootSplit, getViewState: () => ({state:{file:note.path}}),
    loadIfDeferred: async () => { calls.push("load"); },
  };
  ws.iterateAllLeaves = (visit: (l: unknown) => void) => visit(leaf);
  ws.revealLeaf = async (target: unknown) => { expect(target).toBe(leaf); calls.push("reveal"); };
  ws.setActiveLeaf = (target: unknown) => {
    expect(target).toBe(leaf);
    ws.getActiveFile = () => note;
    calls.push("focus");
  };
  await view.enter(note);
  expect(calls).toEqual(["load", "reveal", "focus"]);
  expect(opened).toHaveLength(0);
  await view.onClose();
});

function branchFixture(app: any, dir: any) {
  const root=app.vault.getRoot();
  const branch=(parent:any,name:string)=>{
    const path=parent.isRoot()?name:parent.path+"/"+name;
    const entry={path,name,parent,children:[],isRoot:()=>false};
    parent.children.push(entry);return entry;
  };
  const sub=branch(dir,"子目录"), peer=branch(root,"另一项"), deep=branch(sub,"深层");
  const nested={name:"正文.md",basename:"正文",path:deep.path+"/正文.md",parent:deep,extension:"md",stat:{mtime:2}};
  (deep.children as any[]).push(nested);
  const entries=[...root.children,sub,deep,nested];
  app.vault.getAbstractFileByPath=(path:string)=>entries.find(item=>item.path===path);
  return {root,sub,peer,deep,nested};
}

test("单击立即开合并保留邻居，双击只聚焦一次，返回恢复已展开和收起时的原状",async()=>{
  const {view,app,dir}=await setup();
  const {root,sub,peer,deep}=branchFixture(app,dir);
  view.refresh();
  const click=(item:any,detail=1)=>view.listing.get(item).onclick({detail,stopPropagation(){}});
  click(peer);click(dir);
  const node=view.listing.get(sub);
  view.list.scrollTop=136;
  click(sub);
  expect(view.parentFolder).toBe(root);
  expect(view.listing.get(sub)).toBe(node);
  expect(view.listing.has(deep)).toBeTrue();
  expect(view.listing.has(peer)).toBeTrue();
  click(sub,2);
  expect(view.parentFolder).toBe(sub);
  expect(view.history).toHaveLength(1);
  view.up();
  expect(view.parentFolder).toBe(root);
  expect(view.list.scrollTop).toBe(136);
  expect(view.expanded.has(peer)).toBeTrue();
  expect(view.expanded.has(dir)).toBeTrue();
  expect(view.expanded.has(sub)).toBeFalse();
  click(sub);
  view.list.scrollTop=93;
  click(sub);click(sub,2);view.back();
  expect(view.expanded.has(sub)).toBeTrue();
  expect(view.listing.has(deep)).toBeTrue();
  expect(view.list.scrollTop).toBe(93);
  await view.onClose();
});

test("多层定位保留其他分支，键盘可逐层开合；修饰键只影响选择",async()=>{
  const {view,app,dir,press}=await setup();
  const {root,sub,peer,deep,nested}=branchFixture(app,dir);
  view.refresh();
  view.listing.get(dir).onclick({detail:1,metaKey:true,stopPropagation(){}});
  expect(view.expanded.size).toBe(0);
  view.toggle(peer);
  expect(view.locate(nested)).toBeTrue();
  expect(view.parentFolder).toBe(root);
  expect([...view.expanded]).toEqual([peer,dir,sub,deep]);
  expect(view.selection.cursor).toBe(nested);
  view.focusList();
  press("ArrowLeft");expect(view.selection.cursor).toBe(deep);
  press("ArrowLeft");expect(view.expanded.has(deep)).toBeFalse();
  press("ArrowRight");expect(view.listing.has(nested)).toBeTrue();
  press("Enter");expect(view.parentFolder).toBe(deep);
  press("Escape");expect(view.parentFolder).toBe(root);
  expect(view.expanded.has(peer)).toBeTrue();
  await view.onClose();
});

test("顶栏保留库图标，路径可跨级返回，点击库名恢复滚动与原分支", async () => {
  const { view, app, dir } = await setup();
  const { sub, deep, root } = branchFixture(app,dir);
  const icon = view.bar.children[0];
  expect(icon.icon).toBe("folder-tree");
  expect(view.getIcon()).toBe(icon.icon);
  const labels = () => view.path.parents.map((item: any) => item.textContent);
  expect(view.path.end.textContent).toBe("测试库");
  expect(labels()).toEqual([]);
  view.toggle(dir);
  view.toggle(sub);
  view.list.scrollTop = 91;
  view.toggle(deep, 1);
  view.toggle(deep, 2);
  expect(view.bar.children[0]).toBe(icon);
  expect(labels()).toEqual(["测试库","目录","子目录"]);
  expect(view.path.end.textContent).toBe("深层");
  view.path.parents[1].onclick();
  expect(view.parentFolder).toBe(dir);
  expect(labels()).toEqual(["测试库"]);
  expect(view.path.end.textContent).toBe("目录");
  view.path.parents[0].onclick();
  expect(view.parentFolder).toBe(root);
  expect(view.expanded.has(sub)).toBeTrue();
  expect(view.list.scrollTop).toBe(91);
  expect(view.history).toHaveLength(0);
  await view.onClose();
});

test("新开时仅展开普通非空一级目录，手动收起后刷新不再展开", async () => {
  const { view, app, dir } = await setup();
  const { sub, nested } = branchFixture(app,dir);
  view.stop();
  app.workspace.getActiveFile = () => nested;
  view.start();
  expect([...view.expanded]).toEqual([dir]);
  expect(view.listing.has(sub)).toBeTrue();
  expect(view.listing.has(nested)).toBeFalse();
  view.toggle(dir); view.refresh(true);
  expect(view.expanded.size).toBe(0);
  view.follow(nested);
  expect(view.selection.cursor).toBe(nested);
  await view.onClose();
});

test("斜杠按需打开搜索，清空继续输入，Esc 退出后保留分支和滚动", async () => {
  const { view, dir, press } = await setup();
  view.toggle(dir);
  view.list.scrollTop = 75;
  view.focusList();
  expect(view.finder.hidden).toBeTrue();
  press("/");
  expect(view.bar.hidden).toBeTrue();
  expect(view.finder.hidden).toBeFalse();
  view.search.value = "测试";
  view.search.oninput();
  expect(view.rows.map((f:any) => f.name)).toEqual(["测试.md"]);
  view.search.value = "";
  view.search.oninput();
  expect(view.finder.hidden).toBeFalse();
  expect(view.expanded.has(dir)).toBeTrue();
  view.keyboard({key:"Escape",target:view.search,preventDefault(){},stopPropagation(){}});
  expect(view.finder.hidden).toBeTrue();
  expect(view.bar.hidden).toBeFalse();
  expect(view.list.scrollTop).toBe(75);
  await view.onClose();
});

test("文件、文件夹、多选复制保留扩展名和空格，旧菜单不能复制已移动项目",async()=>{
  const {view,app,note,dir,office,menu}=await setup();
  const copied:string[]=[];
  view.list.ownerDocument.defaultView={navigator:{clipboard:{writeText:async(s:string)=>{copied.push(s);}}}};
  app.vault.adapter={getFullPath:(path:string)=>"/库 Root/"+path};
  const action=(item:any,kind:string)=>menu(item).find((x:any)=>x.title==="复制"+kind+"路径");
  await action(note,"相对").click();
  await action(dir,"绝对").click();
  await action(office,"绝对").click();
  view.selection.items=new Set([note,dir]);
  await action(note,"相对").click();
  await action(note,"绝对").click();
  const pending=action(note,"绝对");
  note.path="旧名称已变化.md";
  await pending.click();
  expect(copied).toEqual(["测试.md","/库 Root/目录","/库 Root/文稿.docx","测试.md\n目录","/库 Root/测试.md\n/库 Root/目录"]);
  await view.onClose();
});

test("Esc 取消拖动只消耗一次，目录开合和原选择不变",async()=>{
  const {view,note,press}=await setup();
  view.focusList();
  view.startDrag(note);
  const branches=new Set(view.expanded);
  expect(press("Escape")).toBe(false);
  expect(view.drag).toBeUndefined();
  expect(view.expanded).toEqual(branches);
  expect(view.selection.cursor).toBe(note);
  await view.onClose();
});

test("右键顶栏复制当前目录，普通展开路径菜单不混入复制操作",async()=>{
  const {view,app,dir}=await setup();
  const writes:string[]=[];
  view.list.ownerDocument.defaultView={navigator:{clipboard:{writeText:async(value:string)=>{writes.push(value);}}}};
  app.vault.adapter={getBasePath:()=>"/测试库",getFullPath:(path:string)=>"/测试库/"+path};
  const menu=(type:string)=>{
    const e:any={type,preventDefault(){},stopPropagation(){}};
    view.ancestors(e);return e.menu.items;
  };
  expect(menu("click").map((e:any)=>e.title)).toEqual(["测试库"]);
  const root=menu("contextmenu");
  await root.at(-2).click();await root.at(-1).click();
  view.go(dir);
  const here=menu("contextmenu");
  await here.at(-1).click();
  await root.at(-1).click();
  expect(writes).toEqual([".","/测试库","/测试库/目录"]);
  await view.onClose();
});
