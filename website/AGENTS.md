# website/

> L2 | 父级：[../AGENTS.md](../AGENTS.md)

- index.html：双语产品介绍页的页面骨架、功能区、入门指南入口和安装区域。
- site.css / dark.css：全站布局、明暗外观及响应式样式。
- panel.js / panel.css：原色海岸上的透明菜单栏、四个分类及玻璃面板，复用场景中的待办、贡献日历和遥控器。
- highlights.js：首屏后的授权、截图、麦克风以及 RC003 按键演示。
- guide.js / guide.css：按信息、待办、工具、系统组织的功能目录与入门指南。scenes/ 提供可复用的双语场景，包括独立的 Air 安装指南。
- locale.js / clock.js：语言选择与时间演示所用的格式化逻辑。
- assets/：页面用的品牌与媒体资源。字体随许可文件分发。
- build.sh：将网站源码及资源复制到 dist/。本地预览入口见 [README.md](README.md)。

网站演示使用浏览器内样例数据。原生功能及菜单栏规则见 [DESIGN.md](../DESIGN.md)。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
