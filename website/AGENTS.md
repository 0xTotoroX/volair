# website/

> L2 | 父级：[../AGENTS.md](../AGENTS.md)

- index.html：双语首页和说明书页面骨架。首屏介绍产品并提供下载，中段为功能总览，灯塔页尾列出系统要求并链接安装与入门。
- site.css / dark.css：全站布局、明暗外观及响应式样式。
- guide.js / guide.css：功能目录、入门指南、搜索及旧链接跳转。首页按信息（含待办）、工具、系统分组。每篇说明显示操作步骤，有配套演示时载入对应场景。
- download.js：点击下载时读取 GitHub 最新正式版，选择已上传的 Volair 或 Vorsmate 安装包，查询失败时打开官方发布页。
- scenes/：双语操作说明与配套演示，包括遥控器、截图以及独立的 Air 安装指南。菜单栏面板一篇采用文字说明。
- locale.js：中英文选择、记忆及地址参数。
- assets/：品牌、摄影和本地字体。fonts/ 包含字标斜体、英文目录正体与中文目录字形，字体随许可文件分发。
- build.sh：将网站源码及资源复制到 dist/。遥控器照片复用 Resources/Remote/RC003.png。本地预览入口见 [README.md](README.md)。

- publish.sh：从已审核修订隔离构建，只向公开仓库的 gh-pages 推送网站产物；应用源码与标签沿原交付流程。

网站演示使用浏览器内样例数据。原生功能及菜单栏规则见 [DESIGN.md](../DESIGN.md)。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
