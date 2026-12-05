# Volair 产品介绍页 · Volair for Mac

首屏以原色海岸为背景，透明菜单栏连接可操作的玻璃面板。试用无人值守授权、截图原位翻译、麦克风优先级和小米 RC003 手势绑定。首页按信息、待办、工具、系统列出 19 项功能。入门指南也涵盖快捷键和两个独立的 Air 插件。Volair 1.0 的演示与公开版下载分别标明版本。

The transparent menu bar sits on the original coastal photograph. Try an authorization session, translate text on the lighthouse image, reorder microphones, or assign an RC003 gesture. The home page lists 19 features across Information, Tasks, Tools and System. The guides also cover Shortcuts and the separate Air companions. The preview and the public download identify their versions.

## 构建与预览 · Build and preview

在仓库根目录运行以下命令。从 `website/dist/` 可以部署到静态服务器的根目录或子目录。

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

[中文](http://127.0.0.1:8070/?lang=zh) · [English](http://127.0.0.1:8070/?lang=en) · [全部功能](http://127.0.0.1:8070/?lang=zh#guide)

## 外观、语言与链接 · Appearance, language and links

页面随浏览器明暗切换，品牌和主要操作沿用 Volair 钴蓝。菜单栏示意沿用本机面板的展翼、分类图标和分组层次，使用网页玻璃材质；启用「减少透明度」时使用实色。两种外观都保留海岸照片和 RC003 遥控器的原色。

The page follows the browser’s light or dark preference and uses Volair’s cobalt accent. The sample popover follows the Mac panel’s layout, with translucent glass in the browser and an opaque surface when Reduce Transparency is enabled. The coastline photo and the app’s RC003 remote artwork keep their colors in both themes.

首次访问跟随浏览器首选语言。点页首的语言链接可切换并记住选择，带 `?lang=zh` 或 `?lang=en` 的地址优先。切换语言会保留当前面板、选项和演示进度。

- `#mic` 打开首屏外麦面板。`#unattended`、`#capture`、`#mic-order`、`#remote-preview` 定位四个首页演示。
- `#features` 定位代表功能，`#install` 直达下载区。两处主下载按钮均指向正式版 DMG。
- `#guide` 与旧链接 `#all-modules` 定位首页的 19 项功能。每项演示有独立链接，例如 [English microphone guide](http://127.0.0.1:8070/?lang=en#guide-audioInput)。旧时间示例链接 `#time` 与 `#clock` 打开时间对照指南。
- `#start` 打开 9 篇入门指南。安装指南可用 `#start-install` 或旧链接 `#guide-install` 打开。

Choose **EN** or **中文** in the header to change language without resetting a demo. The site remembers your choice. A shared link can specify the language and feature. Demos use sample data in the browser and reset on reload.

## 素材 · Assets

展翼和应用图标来自 Volair 项目。首页的海岸照片和截图演示中的灯塔明信片图像均为介绍页生成。Instrument Serif 及其 [SIL 开放字体许可证](./assets/Instrument-Serif-OFL.txt) 随站点分发。
