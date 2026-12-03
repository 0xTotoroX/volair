# Vorsmate 产品介绍页 · Vorsmate for Mac

首页以整屏海岸照片展示可操作的菜单栏面板，可试用外麦锁定、时间对照和截图翻译。在「功能手册」的灯塔明信片上可直接切换原文与译文。点「查看全部 24 项」，或展开下方分类，可以进入 18 个功能模块和 6 篇入门指南。

The interactive menu bar opens over a full-width coastal photograph. Try a microphone disconnect, compare time zones, or translate a screenshot. In the feature guide, toggle the text on the lighthouse postcard or open one of the 24 guides. Each guide includes a hands-on example and Mac instructions. The English instructions also give the Chinese labels used by the app.

## 构建与预览 · Build and preview

在仓库根目录运行以下命令。从 `website/dist/` 可以部署到静态服务器的根目录或子目录。

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

[中文](http://127.0.0.1:8070/?lang=zh) · [English](http://127.0.0.1:8070/?lang=en) · [全部功能](http://127.0.0.1:8070/?lang=zh#guide)

## 外观、语言与链接 · Appearance, language and links

页面随浏览器明暗切换，品牌和主要操作沿用 Vorsmate 钴蓝。菜单栏示意沿用本机面板的展翼、分类图标和分组层次，使用网页玻璃材质；启用「减少透明度」时使用实色。两种外观都保留海岸照片和 RC003 遥控器的原色。

The page follows the browser’s light or dark preference and uses Vorsmate’s cobalt accent. The sample popover follows the Mac panel’s layout, with translucent glass in the browser and an opaque surface when Reduce Transparency is enabled. The coastline photo and the app’s RC003 remote artwork keep their colors in both themes.

首次访问跟随浏览器首选语言。点页首的语言链接可切换并记住选择，带 `?lang=zh` 或 `?lang=en` 的地址优先。切换语言会保留当前面板、选项和演示进度。

- `#mic`、`#time`、`#capture` 打开首页的外麦锁定、时间换算和截图翻译示例。
- `#features` 和 `#install` 分别定位首页的功能手册和安装说明。
- `#guide` 打开完整目录。每项演示有独立的 `#guide-功能ID` 链接，例如 [English microphone guide](http://127.0.0.1:8070/?lang=en#guide-audioInput)。

Choose **EN** or **中文** in the header to change language without resetting a demo. The site remembers your choice. A shared link can specify the language and feature. Demos use sample data in the browser and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Vorsmate 项目。首页的海岸照片和截图演示中的灯塔明信片图像均为介绍页生成。Instrument Serif 及其 [SIL 开放字体许可证](./assets/Instrument-Serif-OFL.txt) 随站点分发。
