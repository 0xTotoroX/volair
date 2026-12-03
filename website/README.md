# Vorsmate 产品介绍页 · Vorsmate for Mac

首页沿用 v0.7.0 的海岸背景、菜单栏面板和三个网页样例。在「功能导览」点「查看全部功能」，或从示例面板的「更多」菜单进入完整指南。每项功能都附有网页样例和在 Mac 上的操作步骤。

The home page includes three hands-on examples in the menu bar panel. Open **All features** from the feature overview or the sample panel’s More menu for all 18 modules and six getting-started guides. English instructions include the Chinese labels used by the Mac app.

## 构建与预览 · Build and preview

在仓库根目录运行以下命令。从 `website/dist/` 可以部署到静态服务器的根目录或子目录。

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

[中文](http://127.0.0.1:8070/?lang=zh) · [English](http://127.0.0.1:8070/?lang=en) · [全部功能](http://127.0.0.1:8070/?lang=zh#guide)

## 语言与链接 · Language and links

首次访问跟随浏览器首选语言。点页首的语言链接可切换并记住选择，带 `?lang=zh` 或 `?lang=en` 的地址优先。切换语言会保留当前面板、选项和演示进度。

- `#mic`、`#time`、`#capture` 打开首页的外麦锁定、时间换算和截图翻译示例。
- `#features` 和 `#install` 分别定位首页的功能导览和安装说明。
- `#guide` 打开完整目录。每项演示有独立的 `#guide-功能ID` 链接，例如 [English microphone guide](http://127.0.0.1:8070/?lang=en#guide-audioInput)。

Choose **EN** or **中文** in the header to change language without resetting a demo. The site remembers your choice. A shared link can specify the language and feature. Demos use sample data in the browser and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Vorsmate 项目，海岸图为介绍页生成。Instrument Serif 及其 [SIL 开放字体许可证](./assets/Instrument-Serif-OFL.txt) 随站点分发。
