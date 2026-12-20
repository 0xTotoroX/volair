// [INPUT] 运行中的 Obsidian、已启用的 Air 与当前宿主样式。
// [OUTPUT] 浅深外观下，对照宿主变量核验操作、分类、色样和警告。
// [POS] node air/tests/obsidian/theme.mjs <库名>，只在不可见的临时文档中切换外观。
// [PROTOCOL] 不操作真实开关、不修改外观配置。用状态属性匹配伪类规则，不移动系统指针。
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";

function verify() {
  const settings = app.plugins.plugins["air-library"]?.settingTab;
  if (app.plugins.loadingPluginId === "air-library") throw Error("请等待 Air 完成重载");
  if (!settings) throw Error("请先启用 Air");
  const frame = document.createElement("iframe");
  frame.style.cssText = "position:fixed;visibility:hidden;pointer-events:none;top:-3000px;left:-3000px";
  document.body.append(frame);
  try {
    const doc = frame.contentDocument;
    const body = doc.body;
    const css = el => frame.contentWindow.getComputedStyle(el);
    const failures = [];
    const results = [];
    let count = 0;
    let scenario;
    function check(label, actual, expected) {
      count++;
      if (actual !== expected) failures.push({scenario,label,actual,expected});
    }
    function withState(el, state, verifyState) {
      const attribute = "data-test-"+state;
      el.setAttribute(attribute,"");
      try { verifyState(); }
      finally { el.removeAttribute(attribute); }
    }
    const style = doc.createElement("style");
    const sheets = Array.from(document.styleSheets).flatMap(sheet => {
      if (sheet.disabled) return [];
      try { return Array.from(sheet.cssRules,rule => rule.cssText); }
      catch { return []; }
    });
    // 在副本中保留规则顺序和选择器优先级，禁用过渡以测量最终值。
    style.textContent = sheets.join(String.fromCharCode(10))
      .replace(/:(hover|focus-visible|focus-within|active)(?![-a-z])/g,"[data-test-$1]")
      + " * {transition:none!important;animation:none!important}";
    doc.head.append(style);
    const source = Object.create(settings);
    source.containerEl = document.createElement("div");
    source.display();
    const controls = source.containerEl.cloneNode(true);
    body.append(controls);
    const airSwitch = controls.querySelector(".checkbox-container");
    const setting = controls.querySelector("[data-air-feature]");
    setting.dataset.testFocusWithin = "";
    const hostSwitch = airSwitch.cloneNode(true);
    body.append(hostSwitch);
    const add = (parent,cls,tag="div") => {
      const el = doc.createElement(tag);
      el.className = cls;
      parent.append(el);
      return el;
    };
    const toolbar = add(body,"air-selection");
    const action = add(toolbar,"air-icon-button clickable-icon","button");
    const swatch = add(toolbar,"air-icon-button","button");
    const dot = doc.createElementNS("http://www.w3.org/2000/svg","svg");
    swatch.append(dot);
    const row = add(add(body,"view-content air-navigation"),"air-n-row");
    const label = add(row,"air-n-label");
    const home = add(body,"view-content air-library");
    const orbit = add(home,"air-library-page air-orbit");
    const folder = add(orbit,"air-orbit-group");
    const entry = add(folder,"air-orbit-door","button");
    folder.style.setProperty("--folder-tone","var(--orbit-1)");
    entry.dataset.testHover = "";
    const legend = add(add(orbit,"air-orbit-legend"),"","button");
    legend.setAttribute("aria-expanded","true");
    const file = add(add(body,"air-merge"),"air-merge-file","button");
    file.setAttribute("aria-current","true");
    const image = add(add(body,"air-image-progress"),"","button");
    const disabled = add(add(body,"air-web-nav"),"air-icon-button","button");
    disabled.disabled = true;
    const warning = add(body,"status-bar-item air-git-warning");
    const error = add(body,"status-bar-item air-git-blocked");
    const probe = add(body,"","span");
    const color = name => {
      if (!css(body).getPropertyValue("--"+name).trim()) throw Error("宿主缺少颜色变量 --"+name);
      probe.style.color = "var(--"+name+")";
      return css(probe).color;
    };
    const mode = document.body.classList.contains("theme-dark") ? "dark" : "light";
    body.className = document.body.className;
    // 从当前强调色推导对照色，避免固定样色刚好和用户设置相同。
    const hostStyle = getComputedStyle(document.body);
    const channels = ["h","s","l"];
    const accent = channels.map(key=>hostStyle.getPropertyValue("--accent-"+key).trim());
    const hue = Number.parseFloat(accent[0]);
    const alternateAccent = [String(Number.isFinite(hue) ? (hue+180)%360 : 164),"60%","42%"];
    for (const theme of ["light","dark"]) {
      body.classList.remove("theme-dark","theme-light");
      body.classList.add("theme-"+theme);
      const seen = new Set();
      for (const alternate of [false,true]) {
        scenario = theme+(alternate ? " / 对照色" : " / 当前色");
        const values = alternate ? alternateAccent : accent;
        channels.forEach((key,i)=>body.style.setProperty("--accent-"+key,values[i]));
        const text = color("text-accent"), ink = color("interactive-accent");
        seen.add(text);
        for (const on of [false,true]) {
          for (const el of [airSwitch,hostSwitch]) el.classList.toggle("is-enabled",on);
          check(on ? "开关开启" : "开关关闭",css(airSwitch).backgroundColor,css(hostSwitch).backgroundColor);
        }
        check("设置焦点",css(setting.querySelector(".air-setting-icon")).color,text);
        check("工具栏常态",css(action).color,color("text-normal"));
        withState(action,"hover",()=>{
          check("工具栏悬停",css(action).color,color("text-accent-hover"));
          withState(action,"active",()=>check("按下",css(action).backgroundColor,color("background-modifier-hover")));
        });
        withState(action,"focus-visible",()=>check("焦点",css(action).outlineColor,ink));
        withState(row,"hover",()=>check("单栏悬停",css(label).color,color("text-accent-hover")));
        row.setAttribute("aria-selected","true");
        check("单栏选中",css(label).color,text);
        row.removeAttribute("aria-selected");
        for (const direction of ["before","after"]) {
          row.dataset.airDrop = direction;
          check("排序 "+direction,css(row).backgroundImage.includes(ink),true);
        }
        row.dataset.airDrop = "into";
        check("移入目录",css(label).color,ink);
        delete row.dataset.airDrop;
        check("同步选中",css(file).color,text);
        check("同步选中底色",css(file).backgroundColor,color("background-modifier-active-hover"));
        check("禁用",css(disabled).pointerEvents,"none");
        check("图片操作",css(image).color,text);
        withState(image,"hover",()=>check("图片悬停",css(image).color,color("text-accent-hover")));
        check("目录悬停",css(entry).color,text);
        check("首页",css(home).backgroundColor,color("background-primary"));
        check("图例展开",css(legend).color,text);
        const tracks = theme === "dark" ? ["#8faee6","#e0a177","#76bdaa","#c39acc"] : ["#526eb1","#ad683a","#29846f","#926497"];
        tracks.forEach((value,i)=>check("星轨 "+i,css(home).getPropertyValue("--orbit-"+i).trim(),value));
        swatch.dataset.testHover = "";
        for (const value of ["#D45145","#C48026","#249372","#417FE2","#9165CE","#838891"]) {
          swatch.style.setProperty("--air-swatch",value);
          probe.style.color = value;
          check("文字色样 "+value,css(dot).color,css(probe).color);
        }
        check("警告",css(warning).color,color("text-warning"));
        check("错误",css(error).color,color("text-error"));
        results.push({theme,alternate,text,ink});
      }
      check("更改强调色",seen.size,2);
    }
    return JSON.stringify({mode,count,results,failures});
  } finally {
    frame.remove();
  }
}

const vault = process.argv[2];
if (!vault) throw Error("请指定 Obsidian 库名");
const result = execFileSync("obsidian",["vault="+vault,"eval","code=("+verify.toString()+")()"],
  {encoding:"utf8",timeout:60000}).trim().replace(/^=>\s*/,"");
if (!result.startsWith("{")) throw Error(result.slice(0,250) || "Obsidian 未返回检查结果");
const report = JSON.parse(result);
console.log(JSON.stringify(report,null,2));
assert.deepEqual(report.failures,[]);
