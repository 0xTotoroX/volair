# Air

Air 浏览器扩展管理新标签页和收藏。Air Obsidian 插件用于房间导航和向 Codex 拖放笔记或文件夹。

## 浏览器

在项目根目录运行 `node air/build.mjs browser`。使用 Chromium 的扩展程序管理页加载 `air/build/browser`，或用 `node air/install.mjs browser <私有扩展目录>` 生成一份本机目录后加载。随包的默认网址位于 `air/src/default-bookmarks.json`。

升级原来的解压扩展时，沿用原目录及浏览器配置文件，在关闭相关新标签页后执行 `node air/install.mjs browser <原扩展目录> --upgrade`，再到扩展程序管理页重新加载。浏览器中的个人分组顺序在首次打开 Air 时复制。

如果旧版收藏保存在 Hub 或浏览器缓存中，在旧扩展的新标签页开发者工具运行本仓库的 `air/migration/export-browser.js`，将导出文件保存在本机。使用 `node air/install.mjs browser <私有扩展目录> --snapshot <导出文件>` 接回个人收藏。确认网址、分组和顺序齐全后再停用旧扩展或解除配对。导出包含网址与排序，配对凭据留在旧浏览器本机。

## Obsidian

运行 `node air/build.mjs obsidian`。退出 Obsidian 后执行 `node air/install.mjs obsidian <笔记库的 .obsidian 目录>`。全新安装时重新打开 Obsidian，在第三方插件中启用 Air。升级时工具接回旧设置、房间顺序、已启用状态和工作区标签，并迁移打开 Air 与切换拖放模式的快捷键。已有的 Air 快捷键优先。重复执行保留已存在的 Air 设置。启动验证后即可从备份移走旧插件目录。

文件列表和 Notebook Navigator 默认使用库内拖放。从 Air 房间可以直接把笔记或文件夹拖到其他应用。从侧栏向外拖放时，用命令面板的「切换跨应用拖放模式」开启，再用同一命令切回库内移动。

两端的安装目录和备份可能包含个人资料。发布只从干净构建目录取包。
