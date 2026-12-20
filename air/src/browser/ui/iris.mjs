// [INPUT] Air 鸢尾紫在浅色和深色界面的对照样。
// [OUTPUT] 浏览器的强调文字、实色控件和选中底色。
// [POS] 仅浏览器 Air 使用。Obsidian 直接继承笔记库主题。
// [PROTOCOL] 更改时检查前景与底色的实际对比度，保持一套主题。
export const iris = {
  light: { text: "#61559b", fill: "#61559b", selected: "#eeecf6" },
  dark: { text: "#bab4e2", fill: "#7164a5", selected: "#353148" },
};
