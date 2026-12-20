// [INPUT] Air 鸢尾紫在浅色和深色界面的对照样。
// [OUTPUT] 两端共用的强调文字、实色控件和选中底色。
// [POS] 浏览器打包与 Obsidian 样式生成共用，不读写笔记库的外观设置。
// [PROTOCOL] 更改时检查前景与底色的实际对比度，保持一套主题。
export const iris = {
  light: { text: "#61559b", fill: "#61559b", selected: "#eeecf6" },
  dark: { text: "#bab4e2", fill: "#7164a5", selected: "#353148" },
};
