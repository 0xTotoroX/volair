# Vorsmate 产品介绍页 · Vorsmate for Mac

整屏原色海岸上的菜单栏面板可以试用麦克风锁定、拔出和重连。往下依次比较同一负载下的两档风扇转速、在灯塔明信片上切换原文与译文、用周五晚上的双时钟对照两地日期。功能总览按信息、工具、系统列出 18 项模块，使用入门另列 6 篇指南。

Try disconnecting and reconnecting a locked USB microphone in the menu bar above the coast. Below, compare fan speeds, read a translation in its original frame, and move a slider to see Friday evening in Los Angeles. Browse 18 features or open the six getting-started guides. Each guide includes a hands-on demo and instructions for the Simplified Chinese Mac app.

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
- `#features` 和 `#install` 分别定位代表功能和下载区。首页与下载区的主按钮直达正式版 DMG。
- `#guide` 打开 18 项功能的可搜索目录。每项演示有独立链接，例如 [English microphone guide](http://127.0.0.1:8070/?lang=en#guide-audioInput)。
- `#start` 打开 6 篇入门指南。安装指南可用 `#start-install` 或旧链接 `#guide-install` 打开。

Choose **EN** or **中文** in the header to change language without resetting a demo. The site remembers your choice. A shared link can specify the language and feature. Demos use sample data in the browser and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Vorsmate 项目。首页的海岸照片和截图演示中的灯塔明信片图像均为介绍页生成。Instrument Serif 及其 [SIL 开放字体许可证](./assets/Instrument-Serif-OFL.txt) 随站点分发。
