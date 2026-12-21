// [INPUT] 本机功能开关、当前站点与浏览器许可。
// [OUTPUT] 独立的同站分组和休眠设置、排版预览、快捷键录入与授权管理。
// [POS] 扩展选项页。与首页收藏和用户真实网页分别运行。
// [PROTOCOL] 切换页面或操作过快时，迟到的结果不能覆盖当前值。
import {
  allSites, applies, automatic, features, fonts, fontLabels, names, readAll, readerDefaults,
  sitePattern, themes, update, type FeatureID, type Settings,
} from "../core/settings";
import { everywhere, revoke, setScope, syncPages } from "../core/sites";
import { actions, combo, speedKeys, validKeys, type SpeedCommand } from "../core/shortcuts";
import { button, dismiss, el, icon, showError, text, toggle, type Icon } from "../ui/controls";
import { preferences, setPreference, type Preferences } from "../tabs/preferences";
import { healthKey, verifierEnabled } from "../tabs/saved-groups";

const heading = document.querySelector("h1")!;
const panel = document.querySelector<HTMLElement>("#panel")!;
const nav = document.querySelector("nav")!;
const pages = { modules:"功能模块", font:"阅读排版", keys:"快捷键", sites:"网站权限" };
type Section = keyof typeof pages;
const activeSite = sitePattern(new URL(location.href).searchParams.get("site") ?? undefined);
const sections = (Object.keys(pages) as Section[]).filter(name => name!=="font" || features.includes("reader"));
for (const name of sections) {
  const link = el("a",{attrs:{href:"#"+name}});
  link.append(icon(name),pages[name]);
  nav.append(link);
}
let state:Settings;
let revision = 0;
let writing = 0;
let needsRefresh = false;
let cancelRecording: (() => void) | undefined;

function row(title:string, glyph?:Icon) {
  const line = el("div",{className:"line"});
  if (glyph) line.append(icon(glyph));
  const caption = el("div",{className:"caption"},[text("strong",title)]);
  line.append(caption);
  return line;
}

function link(title:string, target:Section) {
  const a = el("a",{className:"compact",attrs:{href:"#"+target}});
  a.append(title,icon("next"));
  return a;
}

async function commit(write:() => Promise<unknown>, control?:HTMLInputElement | HTMLButtonElement) {
  dismiss();
  if (control) {
    control.disabled = true;
    control.setAttribute("aria-busy","true");
    control.closest(".line")?.classList.add("pending");
  }
  ++writing;
  ++revision;
  try {
    await write();
    needsRefresh = true;
  } catch (error) {
    showError(error);
    needsRefresh = true;
  } finally {
    if (control) {
      control.disabled = false;
      control.removeAttribute("aria-busy");
      control.closest(".line")?.classList.remove("pending");
    }
    if (--writing === 0 && needsRefresh) void draw();
  }
}

function modules(tabs:Preferences, checkFailed:boolean) {
  for (const id of features) {
    const line = row(names[id],id);
    line.dataset.tool = id;
    if (id === "reader") line.append(link("排版","font"));
    if (id === "speed") line.append(link("键位","keys"));
    if (id === "image-preview") line.append(link("悬停","sites"));
    const input = toggle(names[id],state[id].enabled);
    input.onchange = () => {
      const enabled = input.checked;
      void commit(async () => {
        await update(id, value => { value.enabled = enabled; });
        if (id === "speed" || id === "image-preview") await syncPages();
      },input);
    };
    line.append(input);
    panel.append(line);
  }
  function tabSwitch(key:keyof Preferences,label:string,glyph?:Icon) {
    const line = row(label,glyph);
    line.dataset.tabs = key;
    const input = toggle(label,tabs[key]);
    line.title = input.title = key==="enabled" ? "在新标签页的搜索中查看和整理已打开的网页"
      : key==="group" ? "同一窗口满 3 页时自动分组，已保存的组可从浏览器重新打开"
      : "只检查已有网站权限的页面，切回时重新加载";
    if (key==="group" && tabs.group && checkFailed) {
      line.title = input.title = "暂时无法核对已保存的组，稍后自动重试。仍可追加到已打开的组";
      line.append(el("span",{className:"status",attrs:{role:"status"}},["暂停新建"]));
    }
    if (key==="idle") line.append(link("权限","sites"));
    input.onchange = () => {
      const checked = input.checked;
      void commit(()=>setPreference(key,checked),input);
    };
    line.append(input);
    panel.append(line);
  }
  tabSwitch("enabled","标签页管理","tabs");
  if (tabs.enabled) {
    tabSwitch("group","同站 3 页自动分组");
    tabSwitch("idle","闲置 30 分钟后休眠");
  }
}

function reader() {
  const config = {...state.reader};
  const preview = el("article",{className:"preview",attrs:{"aria-label":"排版预览"}});
  preview.append(text("strong","林间的光"),
    text("p","午后，树影从窗沿慢慢移到书页上。院子里有一棵老银杏，风一过，叶子翻出浅绿色的背面。"),
    text("p","我读完这一段，抬头看了看窗外，又从下一行接着读。"));
  function paint() {
    preview.dataset.theme = config.theme;
    preview.style.fontFamily = config.font === "system" ? "system-ui, sans-serif"
      : config.font === fonts[0] ? '"LXGW Neo ZhiSong Screen","Songti SC","SimSun",serif' : config.font;
    preview.style.fontSize = config.fontSize + "px";
    preview.style.lineHeight = String(config.lineHeight);
    preview.style.maxWidth = config.width + "px";
  }
  function select(key:"font"|"theme", label:string, values:readonly string[], captions:string[]) {
    const control = el("select",{attrs:{"aria-label":label}});
    values.forEach((value,i) => control.append(new Option(captions[i],value,false,config[key] === value)));
    control.onchange = () => {
      const value = control.value;
      Object.assign(config,{[key]:value});
      paint();
      void commit(() => update("reader", item => { Object.assign(item,{[key]:value}); }));
    };
    const line = row(label);
    line.append(control);
    panel.append(line);
  }
  select("font","字体",fonts,fontLabels);
  select("theme","主题",themes,["跟随系统","浅色","深色","纸张"]);
  const ranges = [
    ["fontSize","字号",14,30,1," px"], ["lineHeight","行距",1.4,2.2,0.1,""], ["width","正文宽度",520,960,20," px"],
  ] as const;
  for (const [key,label,min,max,step,unit] of ranges) {
    const line = row(label);
    const range = el("input",{type:"range",attrs:{"aria-label":label,min:String(min),max:String(max),step:String(step)}});
    range.value = String(config[key]);
    const output = el("output",{text:range.value + unit});
    range.oninput = () => {
      config[key] = range.valueAsNumber;
      output.textContent = range.value + unit;
      paint();
    };
    range.onchange = () => {
      const value = range.valueAsNumber;
      void commit(() => update("reader", item => { item[key] = value; }));
    };
    line.append(range,output);
    panel.append(line);
  }
  const reset = button("恢复默认排版",undefined,"恢复默认排版");
  reset.className = "subtle";
  reset.onclick = () => void commit(() => update("reader", value => { Object.assign(value,readerDefaults); }),reset);
  panel.append(reset,preview);
  paint();
}

function record(control:HTMLButtonElement, action:SpeedCommand) {
  cancelRecording?.();
  const previous = control.textContent;
  const cancel = () => {
    control.textContent = previous;
    control.removeAttribute("data-recording");
    control.onkeydown = control.onblur = null;
    cancelRecording = undefined;
  };
  cancelRecording = cancel;
  control.textContent = "按新键 · Esc 取消";
  control.dataset.recording = "";
  control.focus();
  control.onblur = cancel;
  control.onkeydown = e => {
    if (e.key === "Tab") return cancel();
    e.preventDefault();
    if (e.key === "Escape") return cancel();
    if (e.repeat || e.isComposing || /^(Shift|Alt|Control|Meta)$/.test(e.key)) return;
    const key = combo(e);
    if (!validKeys({...state.speed.keys,[action]:key})) {
      return showError(Error("此按键不可用或已被其他倍速操作占用"));
    }
    cancel();
    void commit(() => update("speed", config => {
      config.keys[action] = key;
      if (!validKeys(config.keys)) throw Error("此按键已被其他倍速操作占用");
    }),control);
  };
}

async function shortcuts(seq:number) {
  if (features.includes("speed")) {
    const captions = {increase:"增加 0.5 倍速",decrease:"降低 0.5 倍速",reset:"恢复 1 倍速"};
    panel.append(text("h2","视频倍速"));
    for (const action of actions) {
      const line = row(captions[action]);
      const key = button("录入"+captions[action],undefined,state.speed.keys[action]);
      key.className = "keycap";
      key.onclick = () => record(key,action);
      line.append(key);
      panel.append(line);
    }
    const reset = button("恢复默认键位",undefined,"恢复默认键位");
    reset.className = "subtle";
    reset.onclick = () => void commit(() => update("speed", item => { item.keys = {...speedKeys}; }),reset);
    panel.append(reset,link("设置网站权限","sites"));
  }
  const shortcuts = await chrome.commands.getAll();
  const commands = ["_execute_action", ...features].flatMap(id => shortcuts.filter(c => c.name === id));
  if (!commands.length || seq !== revision) return;
  panel.append(text("h2","浏览器快捷键"));
  for (const command of commands) {
    const line = row(command.name === "_execute_action" ? "打开 Air" : names[command.name as FeatureID]);
    line.append(text("span",command.shortcut || "未设置","shortcut"));
    panel.append(line);
  }
  const buttonOpen = button("在浏览器中设置",undefined,"在浏览器中设置");
  buttonOpen.className = "subtle";
  buttonOpen.onclick = () => void chrome.tabs.create({url:"chrome://extensions/shortcuts"}).catch(showError);
  panel.append(buttonOpen);
}

async function sites(seq:number, tabs:Preferences) {
  for (const id of automatic) {
    const item = state[id];
    const name = id === "speed" ? "倍速快捷键" : "图片悬停预览";
    const group = el("section",{attrs:{"data-scope":id}});
    group.append(text("h2",name));
    if (!item.enabled) {
      const paused = row("工具已停用");
      paused.append(link("前往开启","modules"));
      group.append(paused);
      panel.append(group);
      continue;
    }
    function siteToggle(label:string, on:boolean, pattern?:string) {
      const line = row(label);
      const control = toggle(name+" · "+label,on);
      control.onchange = () => {
        const desired = control.checked;
        void commit(() => setScope(id,desired,pattern),control);
      };
      line.append(control);
      group.append(line);
    }
    if (activeSite) siteToggle(new URL(activeSite).hostname,applies(item,activeSite),activeSite);
    siteToggle("所有网站",everywhere(item));
    if (id === "image-preview") {
      const line = row("仅按住 Alt 或 ⌥ 时预览");
      const input = toggle("仅按住 Alt 或 ⌥ 时预览",state["image-preview"].requireAlt);
      input.onchange = () => void commit(() => update("image-preview", value => { value.requireAlt = input.checked; }),input);
      line.append(input);
      group.append(line);
    }
    const entries = everywhere(item) ? item.excluded : item.sites;
    for (const pattern of entries.filter(p => p !== activeSite)) {
      const label = new URL(pattern).host;
      const line = row(label);
      if (everywhere(item)) line.append(text("span","已排除","status"));
      const clear = button((everywhere(item) ? "取消排除 " : "移除 ")+label,"close");
      clear.onclick = () => void commit(() => setScope(id,everywhere(item),pattern),clear);
      line.append(clear);
      group.append(line);
    }
    panel.append(group);
  }
  const [{origins},allowed] = await Promise.all([
    chrome.permissions.getAll(),
    tabs.enabled && activeSite ? chrome.permissions.contains({origins:[activeSite]}) : false,
  ]);
  if (seq !== revision) return;
  const granted = origins?.filter(value => value.startsWith("http")) ?? [];
  if (tabs.enabled && activeSite && !allowed) {
    const line = row(new URL(activeSite).hostname);
    const grant = button("授权本站",undefined,"授权本站");
    grant.className = "subtle";
    grant.onclick = () => void commit(async()=>{
      if (!await chrome.permissions.request({origins:[activeSite]})) throw Error("未获得本站权限");
    },grant);
    line.append(grant);
    panel.append(text("h2","标签页休眠"),line);
  }
  if (!activeSite) {
    const help = el("details",{className:"scope-help"});
    help.append(el("summary",{text:"如何只授权一个网站？"}),
      text("p","在目标网页点 Air 的齿轮，再到「网站权限」选择该网站。"));
    panel.append(help);
  }
  if (!granted.length) return;
  panel.append(text("h2","浏览器已授权"));
  const all = allSites.every(p => granted.includes(p));
  for (const pattern of all ? [allSites[0]] : granted) {
    const line = row(all ? "所有网站" : pattern.replace(/\/\*$/,""));
    const remove = button("撤销权限",undefined,"撤销权限");
    remove.className = "subtle revoke";
    remove.title = "撤销后，该范围内的倍速快捷键、图片悬停和标签页休眠都会停用";
    remove.onclick = () => void commit(() => revoke(pattern), remove);
    line.append(remove);
    panel.append(line);
  }
}

async function draw() {
  if (writing) { needsRefresh = true; return; }
  needsRefresh = false;
  const seq = ++revision;
  const section = sections.find(name => "#"+name === location.hash) ?? "modules";
  const focus = document.activeElement?.getAttribute("aria-label");
  try {
    const [fresh,tabs,health] = await Promise.all([readAll(),preferences(),
      section==="modules" && verifierEnabled() ? chrome.storage.local.get(healthKey) : undefined]);
    if (seq !== revision) return;
    state = fresh;
    cancelRecording?.();
    heading.textContent = pages[section];
    for (const link of nav.querySelectorAll("a")) {
      if (link.hash === "#"+section) link.setAttribute("aria-current","page");
      else link.removeAttribute("aria-current");
    }
    panel.replaceChildren();
    if (section === "modules") modules(tabs,health?.[healthKey]==="unavailable");
    if (section === "font") reader();
    if (section === "keys") await shortcuts(seq);
    if (section === "sites") await sites(seq,tabs);
    if (seq === revision && focus) {
      Array.from(panel.querySelectorAll<HTMLElement>("[aria-label]"))
        .find(el => el.getAttribute("aria-label") === focus)?.focus({preventScroll:true});
    }
  } catch (error) { showError(error); }
}
window.addEventListener("hashchange", () => { dismiss(); void draw(); });
chrome.storage.local.onChanged.addListener(() => void draw());
chrome.permissions.onRemoved.addListener(() => void draw());
void draw();
