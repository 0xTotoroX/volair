# Volair 产品介绍页 · Volair for Mac

首屏介绍 Volair 并提供 Mac 版下载。功能总览可搜索 19 项功能，按信息、工具和系统分组，「待办」列在信息组。页底灯塔上的「安装与入门」收录安装、快捷键和 Air 插件等 9 篇指南，旁边列出 Mac 系统要求。

The home page opens on the coastline with the Mac download. Its searchable directory links to 19 feature guides. The lighthouse footer lists Mac compatibility and links to nine installation and getting-started guides.

## 构建与预览 · Build and preview

在仓库根目录运行以下命令。从 `website/dist/` 可以部署到静态服务器的根目录或子目录。

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

[中文](http://127.0.0.1:8070/?lang=zh) · [English](http://127.0.0.1:8070/?lang=en) · [全部功能](http://127.0.0.1:8070/?lang=zh#guide)

## 官网部署 · Production deployment

[volair.0xtotoro.com](https://volair.0xtotoro.com/) 由 GitHub Pages 托管。在官方仓库本地检出中运行 `bash website/publish.sh <已审核的修订>`，需要 GitHub CLI 登录及仓库写入权限。脚本从指定提交重新构建，将纯静态文件发到独立 `gh-pages` 分支。Pages 读取该分支根目录，Cloudflare 中 `volair` 的 DNS-only CNAME 指向 `0xtotorox.github.io`。执行后核对公网 HTTPS、两种语言和下载链接。

## 外观、语言与链接 · Appearance, language and links

页面随浏览器明暗偏好切换，使用钴蓝强调色和透明导航。海岸和灯塔照片的边缘融入目录的浅雾蓝或深海蓝底色。Volair 字标使用 Cormorant Garamond 斜体，目录标题配简体中文宋体和同款英文正体，功能链接沿用系统字体。

导航和首屏的下载链接共用 GitHub 最新正式版入口。普通点击时查询该版本的 Mac 安装包，兼容 Volair 与旧名 Vorsmate。无法确认安装包时打开官方最新发布页。

首次访问跟随浏览器语言。点页首语言链接会记住选择，并保留所在章节和说明书演示进度。分享链接可用 `?lang=zh` 或 `?lang=en` 指定语言。

- `#top` 返回首页，`#download` 和 `#get` 定位首屏下载按钮。`#install` 定位页底的系统要求与入门链接。
- `#guide`、`#features` 和 `#all-modules` 定位功能总览。`#start` 是入门指南，`#start-install` 打开安装说明。
- 旧的首页演示链接 `#unattended`、`#capture`、`#mic-order` 和 `#remote-preview` 分别转至对应功能说明。`#mic` 返回海岸首屏，`#time` 和 `#clock` 打开时间对照说明。

Choose **EN** or **中文** in the header to switch languages. The site remembers your choice and follows the browser’s light or dark appearance. Guide demos use sample data and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Volair 项目。首屏海岸与页底灯塔均为介绍页生成的照片。截图使用说明也使用灯塔原图。

字体由网站本地提供。Noto Serif SC 字体文件包含首页中文标题和分组名使用的十个汉字。各字体随附 SIL 开放字体许可证。[Cormorant Garamond](./assets/fonts/Cormorant-Garamond-OFL.txt) · [Noto Serif SC](./assets/fonts/Noto-Serif-SC-OFL.txt) · [Instrument Serif](./assets/Instrument-Serif-OFL.txt)
