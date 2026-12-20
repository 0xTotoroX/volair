// [INPUT] Air 基准紫与系统明暗外观。
// [OUTPUT] 浏览器首页、设置、页内面板和阅读工具使用的同一组颜色及开关。
// [POS] 构建时写入两个独立页面，按需脚本在自己的 Shadow DOM 内直接引用。
// [PROTOCOL] 紫色只从两端共用的色板读取。警告、正文纸张与内容本身有独立含义。
import { iris } from "../../accent.mjs";
export const purple = iris.light.text;
export const darkAccent = iris.dark.text;

export const palette = `
  --paper:light-dark(#fafafd,#1f1f20);
  --ink:light-dark(#24232a,#efeff3);
  --muted:light-dark(#666570,#b4b2bf);
  --line:light-dark(#e2e1e8,#404047);
  --key:light-dark(#fff,#2c2c31);
  --hover:light-dark(#f1f0f6,#37363f);
  --press:light-dark(#e8e7ef,#43414d);
  --accent:light-dark(${purple},${darkAccent});
  --on:light-dark(${iris.light.fill},${iris.dark.fill});
  --selected:light-dark(${iris.light.selected},${iris.dark.selected});
  --off:light-dark(#8d8c98,#73727e);
  --danger:light-dark(#a2322b,#ffaca4);
  --on-ink:#fff;
  accent-color:var(--accent);
`;

export const switchStyle = `
.switch {
  appearance:none; position:relative; display:inline-block; box-sizing:border-box;
  flex:none; width:34px; height:20px; padding:0; border:0; border-radius:12px;
  background:var(--off); cursor:pointer;
}
.switch::after {
  content:""; position:absolute; left:2px; top:2px; width:16px; height:16px;
  border-radius:50%; background:var(--on-ink); transition:transform 120ms;
}
.switch:checked { background:var(--on); }
.switch:checked::after { transform:translateX(14px); }
@media (prefers-reduced-motion:reduce) { .switch::after { transition:none; } }
@media (forced-colors:active) { .switch { appearance:auto; } .switch::after { display:none; } }
`;
