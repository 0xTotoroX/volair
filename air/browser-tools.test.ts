// [INPUT] 模块默认值、快捷键、辅助图像和临时扩展安装目录。
// [OUTPUT] 权限、键位、独立打包及收藏保护回归。
// [POS] 离线工具测试，不读取日常浏览器配置。
// [PROTOCOL] 新增功能检查模块间依赖和升级路径。
import { expect, test } from "bun:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { execFileSync } from "node:child_process";
import { allSites, applies, features, parse, readerDefaults, sitePattern } from "./src/browser/core/settings";
import { combo, validKeys, speedKeys } from "./src/browser/core/shortcuts";
import { sourceFor, placement } from "./src/browser/features/image-preview";
import { panelPosition } from "./src/browser/popup/position";
import { iris } from "./src/accent.mjs";
import { palette, purple, darkAccent, switchStyle } from "./src/browser/ui/theme.mjs";
import { panelStyle } from "./src/browser/popup/style";
import { rateLabel } from "./src/browser/ui/rate-icon";
import { browserFiles, browserManifest } from "./browser-package.mjs";

test("两端共用鸢尾紫，浏览器弹窗与设置使用同一套开关", () => {
  expect(purple).toBe("#61559b");
  expect(darkAccent).toBe("#bab4e2");
  expect(iris.dark.fill).toBe("#7164a5");
  expect(palette).toContain(`--on:light-dark(${iris.light.fill},${iris.dark.fill})`);
  expect(palette).toContain(`--accent:light-dark(${purple},${darkAccent})`);
  expect(panelStyle).toContain(palette);
  expect(panelStyle).toContain(switchStyle);
  expect(panelStyle.match(/\.switch:checked\s*\{/g)).toHaveLength(1);
  const css = fs.readFileSync(path.join(import.meta.dir,"src/obsidian.css"),"utf8");
  expect(css).toMatch(/\.air-selection button\.air-icon-button:is\(:hover,:focus-visible\)\s*\{\s*color: var\(--text-accent\)/);
  expect(css).not.toContain("--glass-tint");
  expect(css).toContain("--text-accent: var(--air-ink-accent)");
  expect(css).toContain("--interactive-accent: var(--air-fill-accent)");
});

test("面板贴近屏幕可见区域，处理窗口越界、缩放和窄屏", () => {
  const full = {width:1302,height:900,top:0,left:0,viewWidth:1302,viewHeight:900,
    clippedRight:0,clippedTop:0,clippedBottom:0};
  expect(panelPosition(full,1)).toEqual({right:14,top:12,width:304,maxHeight:876});
  expect(panelPosition({...full,clippedRight:205},1).right).toBe(219);
  expect(panelPosition({...full,clippedRight:205},1.25).right).toBe(178);
  const small = panelPosition({...full,viewWidth:260,viewHeight:272,left:100,top:18},1);
  expect(small).toEqual({right:950,top:30,width:244,maxHeight:248});
  const docked = panelPosition({...full,width:245,viewWidth:245,clippedRight:205},1);
  expect(docked).toEqual({right:8,top:12,width:229,maxHeight:876});
  expect(panelPosition({...full,clippedTop:100,clippedBottom:40},1).maxHeight).toBe(736);
});

test("工具栏只显示实际倍速，普通页面恢复原图标", () => {
  expect([undefined,0,Infinity,NaN,-1].map(rateLabel)).toEqual(["","","","",""]);
  expect([1,1.25,1.5,2.5,3.999999].map(rateLabel)).toEqual(["1","1.25","1.5","2.5","4"]);
});

test("图标和快捷键共用按需注入的圆角面板，保留四个工具命令和遥控器", () => {
  const commands = browserManifest.commands;
  expect(Object.keys(commands).sort()).toEqual(["_execute_action","image-preview","outline","pip","reader"]);
  for (const platform of ["mac","default"]) {
    const keys = Object.values(commands).map(item=>item.suggested_key?.[platform]).filter(Boolean);
    expect(keys).toHaveLength(4);
    expect(new Set(keys).size).toBe(4);
    expect(commands._execute_action.suggested_key[platform]).toBe(platform === "mac" ? "MacCtrl+Shift+A" : "Alt+Shift+A");
  }
  expect(browserManifest.action).not.toHaveProperty("default_popup");
  expect(browserFiles).toContain("popup.js");
  expect(browserFiles).not.toContain("popup.html");
  expect(browserManifest).not.toHaveProperty("web_accessible_resources");
  expect(speedKeys).toEqual({increase:"Numpad8",decrease:"Numpad2",reset:"Numpad5"});
});

test("网页功能默认停用，常驻脚本与网站权限只按需申请", () => {
  expect(features).toEqual(["reader","outline","speed","pip","image-preview"]);
  for (const id of features) expect(parse(id,undefined).enabled).toBe(false);
  expect(browserManifest.permissions).toEqual(["favicon","activeTab","scripting","storage"]);
  expect(browserManifest).not.toHaveProperty("host_permissions");
  expect(browserManifest).not.toHaveProperty("content_scripts");
  expect(browserManifest.chrome_url_overrides.newtab).toBe("newtab.html");
  expect(browserFiles).not.toContain("bookmarks.json");
  expect(new Set(browserFiles).size).toBe(browserFiles.length);
});

test("站点授权按协议与主机匹配，排除项覆盖通配，其他模块仍关闭", () => {
  const one = "https://news.test/*";
  expect(sitePattern("https://news.test:443/article?session=abcd#1")).toBe(one);
  for (const bad of ["chrome://extensions", "file:///tmp/test", "data:text/html,hi", "not a URL"]) {
    expect(sitePattern(bad)).toBeUndefined();
  }
  const saved = parse("speed",{enabled:true,sites:[one,one,"bad","file:///*","https://*.test/*"]});
  expect(saved.sites).toEqual([one]);
  expect(applies(saved,one)).toBe(true);
  expect(applies(saved,"http://news.test/*")).toBe(false);
  expect(applies(saved,"https://www.news.test/*")).toBe(false);
  const image = parse("image-preview",{enabled:true,sites:allSites,excluded:[one]});
  expect(applies(image,one)).toBe(false);
  expect(applies(image,"https://media.test/*")).toBe(true);
  expect(applies({...image,enabled:false},"https://media.test/*")).toBe(false);
  expect(applies(image,undefined)).toBe(false);
  expect(parse("reader",{enabled:"true",width:0,font:"bad",fontSize:NaN,theme:"other"}))
    .toEqual({...readerDefaults,enabled:false});
});

test("调速只认小键盘和配置的修饰键，存储键名重排不产生冲突", () => {
  expect(combo({code:"Numpad8"} as KeyboardEvent)).toBe("Numpad8");
  expect(combo({code:"Digit8"} as KeyboardEvent)).not.toBe("Numpad8");
  expect(combo({code:"Numpad8",ctrlKey:true} as KeyboardEvent)).toBe("Control+Numpad8");
  expect(validKeys({...speedKeys,increase:"Numpad2"})).toBe(false);
  expect(validKeys({...speedKeys,reset:"Space"})).toBe(false);
  expect(validKeys({...speedKeys,reset:"Alt+KeyR"})).toBe(true);
  const roundTrip = parse("speed",{keys:{reset:"Numpad5",decrease:"Numpad2",increase:"Numpad8"}});
  expect(JSON.stringify(roundTrip)).toBe(JSON.stringify(parse("speed",{})));
  expect(parse("speed",{keys:{...speedKeys,reset:"Numpad2"}}).keys).toEqual(speedKeys);
});

test("只选已声明的同来源图片候选，小窗口收缩，原图够大时不重复放大", () => {
  const img = {
    currentSrc:"https://cdn.test/thumb.jpg",baseURI:"https://news.test/",width:160,
    srcset:"https://cdn.test/big.jpg 800w, https://other.test/extra.jpg 900w",closest:()=>null,
  } as unknown as HTMLImageElement;
  expect(sourceFor(img)).toBe("https://cdn.test/big.jpg");
  img.srcset = "javascript:alert(1) 2x, https://other.test/extra.jpg 3x";
  expect(sourceFor(img)).toBe(img.currentSrc);
  for (const [left,top] of [[0,0],[177,354],[87,235]]) {
    const rect = {width:140,height:88,left,top,right:left+140,bottom:top+88} as DOMRectReadOnly;
    const point = placement(rect,940,630,320,480)!;
    expect(point).not.toBeNull();
    expect(point.x).toBeGreaterThanOrEqual(0);
    expect(point.x+point.w).toBeLessThanOrEqual(320);
    expect(point.y+point.h).toBeLessThanOrEqual(480);
  }
  expect(placement({left:0,top:0,right:320,bottom:480,width:320,height:480} as DOMRectReadOnly,320,480,320,480)).toBeNull();
});

test("各网页功能不能直接导入其他功能，公共能力不依赖业务", () => {
  const root = path.join(import.meta.dir, "src/browser");
  const scan = new Bun.Transpiler({loader:"ts"});
  for (const file of new Bun.Glob("{core,shared,features}/**/*.ts").scanSync({cwd:root})) {
    const source = path.join(root,file);
    const {imports} = scan.scan(fs.readFileSync(source,"utf8"));
    for (const entry of imports) {
      const target = path.relative(root,path.resolve(path.dirname(source),entry.path));
      if (!target.startsWith("features/")) continue;
      assert.equal(file.split("/")[0],"features",file);
      assert.equal(file.split("/")[1],target.split("/")[1],file+" → "+target);
    }
  }
});

test("从同一清单安装和升级，个人收藏、旧排序和扩展身份保持原样", () => {
  const root=fs.mkdtempSync(path.join(os.tmpdir(),"air-upgrade-test-"));
  try {
    const source=path.join(root,"air");
    const target=path.join(root,"fixture");
    fs.cpSync(import.meta.dir,source,{recursive:true,filter:p=>p!==path.join(import.meta.dir,"build")});
    const run=(script:string,...args:string[])=>execFileSync("node",[path.join(source,script),"browser",...args],
      {env:{...process.env,TMPDIR:root},stdio:"pipe"});
    run("build.mjs");
    run("install.mjs",target);
    const output=path.join(source,"build/browser");
    const manifest=path.join(target,"manifest.json");
    for (const name of browserFiles) {
      assert.deepEqual(fs.readFileSync(path.join(target,name)),fs.readFileSync(path.join(output,name)));
    }
    const tools = fs.readFileSync(path.join(output,"tools.css"),"utf8");
    expect(tools).toContain(palette);
    expect(tools).toContain(switchStyle);
    expect(tools.match(/\.switch:checked\s*\{/g)).toHaveLength(1);
    expect(fs.readFileSync(path.join(output,"air.css"),"utf8")).toContain(palette);
    const obsolete = ["popup.html","edge.js","trial.js","trial.css","trial.html","coast.webm"];
    for (const name of obsolete) {
      expect(fs.existsSync(path.join(output,name))).toBe(false);
      fs.writeFileSync(path.join(target,name),"obsolete");
    }
    const before = JSON.stringify({lists:[{title:"自定义",items:[{name:"测试",url:"https://fixture.test/"}]}]});
    const order = '["自定义"]';
    fs.writeFileSync(path.join(target,"bookmarks.json"),before);
    fs.writeFileSync(path.join(target,"group-order.json"),order);
    fs.writeFileSync(manifest, JSON.stringify({...browserManifest,action:{...browserManifest.action,default_popup:"popup.html"},key:"fixture-identity"}));
    fs.writeFileSync(path.join(target,"options.js"),"old");
    run("install.mjs",target,"--upgrade");
    for (const name of obsolete) expect(fs.existsSync(path.join(target,name))).toBe(false);
    expect(fs.readFileSync(path.join(target,"bookmarks.json"),"utf8")).toBe(before);
    expect(fs.readFileSync(path.join(target,"group-order.json"),"utf8")).toBe(order);
    expect(JSON.parse(fs.readFileSync(manifest,"utf8")).key).toBe("fixture-identity");
    expect(fs.readFileSync(path.join(target,"options.js"),"utf8")).not.toBe("old");
    // 逐个移走业务目录，其他入口仍须构建和升级。还要清理已有目录中的旧脚本。
    const personal = path.join(target,"custom.js");
    fs.writeFileSync(personal,"keep");
    for (const id of features) {
      const dir = path.join(source,"src/browser/features",id);
      const parked = path.join(root,id);
      fs.renameSync(dir, parked);
      run("build.mjs");
      run("install.mjs",target,"--upgrade");
      for (const feature of features) {
        const entry = feature + ".js";
        expect(fs.existsSync(path.join(output,entry))).toBe(feature !== id);
        expect(fs.existsSync(path.join(target,entry))).toBe(feature !== id);
      }
      expect(fs.existsSync(path.join(target,"keys.js"))).toBe(id !== "speed");
      expect(fs.existsSync(path.join(target,"hover.js"))).toBe(id !== "image-preview");
      expect(fs.readFileSync(personal,"utf8")).toBe("keep");
      expect(fs.readFileSync(path.join(target,"bookmarks.json"),"utf8")).toBe(before);
      expect(fs.readFileSync(path.join(target,"group-order.json"),"utf8")).toBe(order);
      fs.renameSync(parked,dir);
    }
    run("build.mjs");
    const beforeFailure = fs.readFileSync(manifest,"utf8");
    fs.unlinkSync(path.join(output,"popup.js"));
    expect(()=>run("install.mjs",target,"--upgrade")).toThrow();
    expect(fs.readFileSync(manifest,"utf8")).toBe(beforeFailure);
  } finally {
    fs.rmSync(root,{recursive:true,force:true});
  }
},60000);
