// [INPUT] Obsidian 样式源码和构建入口。
// [OUTPUT] 宿主主题变量不被插件重新定义，交互与内容色互相独立。
// [POS] 在离线测试中阻止把浏览器色板重新注入笔记库。
// [PROTOCOL] 真实宿主的控件颜色另用 tests/obsidian/theme.mjs 验证。
import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const source = (file:string) => readFileSync(join(import.meta.dir,file),"utf8");
const css = ["obsidian.css","obsidian/navigation/style.css","obsidian/sync/style.css",
  "obsidian/images/style.css","atlas/style.css"].map(file=>source("src/"+file)).join("\n");

test("Obsidian 使用主题变量，不覆盖宿主控件或导入浏览器色板", () => {
  expect(css).not.toMatch(/--(?:text-accent(?:-hover)?|interactive-accent(?:-hover)?|background-modifier-active-hover)\s*:/);
  expect(css).not.toMatch(/--air-(?:ink-accent|fill-accent|selected)|--glass-tint|\.checkbox-container\.is-enabled/);
  expect(source("build.mjs")).not.toMatch(/\biris\b|--air-(?:ink-accent|fill-accent|selected)/);
  expect(css).toContain("var(--text-accent-hover)");
  expect(css).toContain("var(--interactive-accent)");
});

test("分组、文字色样和同步警告不借用交互强调色", () => {
  expect(css).toContain("var(--folder-tone)");
  expect(css).toContain("var(--air-swatch, currentColor)");
  expect(css).toMatch(/\.air-git-warning\s*\{\s*color:\s*var\(--text-warning\)/);
  expect(css).toMatch(/\.air-git-blocked\s*\{\s*color:\s*var\(--text-error\)/);
});
