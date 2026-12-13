# Air

父级见 [项目地图](../AGENTS.md)。浏览器扩展与 Obsidian 插件均显示 Air。两个宿主分别构建、安装和升级。

| 路径 | 职责 |
| --- | --- |
| `build.mjs` | 用 Bun 输出两个独立的宿主入口与清单 |
| `src/ext-entry.ts`、`src/site-*`、`src/group-order.ts` | 新标签页、搜索、本机收藏、分组排序与同窗口复用 |
| `src/launcher.css`、`src/site-field.ts` | 浏览器 Air 字标使用本机 Georgia 粗斜体。浏览器与 Obsidian 星轨首页共用指针笔触和浅深底色 |
| `src/browser-migration.ts`、`migration/export-browser.js` | 复制已验证的旧顺序、导出本机或旧 Hub 的个人收藏 |
| `src/obsidian-*` | 房间导航、排序、标签复用和 macOS 文件拖放 |
| `migration/obsidian.mjs`、`install.mjs` | 迁移笔记库设置、工作区与已知命令快捷键，写入前备份并保留恢复入口 |

个人收藏、配对凭据、笔记库和测试宿主用户目录只留在本机。发布包只分发源文件列出的默认网址。修改宿主配置或迁移契约时核对本页及 [安装说明](README.md)。
