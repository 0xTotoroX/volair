# Volair 产品介绍页 · Volair for Mac

首页由整屏原色海岸、可搜索的功能总览和一幅低饱和度的灯塔照片组成。首屏提供 Mac 下载。目录里的 19 项功能直达对应说明，「安装与入门」可查找安装、快捷键和 Air 插件等 9 篇指南。

The home page opens on the coastline with the Mac download. Its searchable directory links to 19 feature guides and nine getting-started guides. A muted lighthouse photograph closes the page.

## 构建与预览 · Build and preview

在仓库根目录运行以下命令。从 `website/dist/` 可以部署到静态服务器的根目录或子目录。

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

[中文](http://127.0.0.1:8070/?lang=zh) · [English](http://127.0.0.1:8070/?lang=en) · [全部功能](http://127.0.0.1:8070/?lang=zh#guide)

## 外观、语言与链接 · Appearance, language and links

页面随浏览器明暗偏好切换，使用钴蓝强调色和透明的网站导航。低饱和度只应用于页底的灯塔照片。

首次访问跟随浏览器语言。点页首语言链接会记住选择，并保留所在章节和说明书演示进度。分享链接可用 `?lang=zh` 或 `?lang=en` 指定语言。

- `#top` 返回首页，`#download` 和 `#get` 定位首屏下载按钮。`#install` 保留原页尾位置，现在展示灯塔照片。
- `#guide`、`#features` 和 `#all-modules` 定位功能总览。`#start` 是入门指南，`#start-install` 打开安装说明。
- 旧的首页演示链接 `#unattended`、`#capture`、`#mic-order` 和 `#remote-preview` 分别转至对应功能说明。`#mic` 返回海岸首屏，`#time` 和 `#clock` 打开时间对照说明。

Choose **EN** or **中文** in the header to switch languages. The site remembers your choice and follows the browser’s light or dark appearance. Guide demos use sample data and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Volair 项目。首屏海岸与页底灯塔均为介绍页生成的照片。截图使用说明也使用灯塔原图。Instrument Serif 及其 [SIL 开放字体许可证](./assets/Instrument-Serif-OFL.txt) 随站点分发。
