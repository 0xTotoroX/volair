# Vorsmate 交互指南 · Interactive guide

面向 Vorsmate v0.7.0 的双语静态介绍页。三个推荐场景可直接打开演示。完整指南按信息、工具、系统和入门分类，每项都有独立链接、网页样例和 Mac 使用步骤。

A bilingual site for Vorsmate v0.7.0. Each entry has a shareable link, a browser-local demo and steps for the Mac app. English guides include the Chinese menu labels used in the shipping app.

## 构建和预览 · Build and preview

在仓库根目录运行以下命令。构建使用本地文件，无需安装依赖。Run these commands at the repository root. The build uses local assets and requires no package installation.

```sh
sh website/build.sh
python3 -m http.server 8070 --bind 127.0.0.1 --directory website/dist
```

打开 [中文预览](http://127.0.0.1:8070/?lang=zh) 或 [English preview](http://127.0.0.1:8070/?lang=en)。将 `website/dist/` 的内容部署到静态服务器的根目录或子目录即可。Serve the contents of `website/dist/` from a static host, including a subdirectory.

## 语言与导航 · Language and navigation

首次访问跟随浏览器首选语言，中文浏览器显示中文，其余显示英文。可在页首切换，浏览器会保存选择。带 `?lang=zh` 或 `?lang=en` 的链接优先使用指定语言。切换语言保留正在试用的功能和样例数据。刷新会重置样例，真实 Mac 设备、文件和系统设置不受影响。

The language switch keeps the selected feature and its demo state. Explicit language links take precedence over a saved preference. Browser language is used on a first visit. Demos use sample data and reset on reload.

例如 [中文麦克风指南](http://127.0.0.1:8070/?lang=zh#audioInput) 和 [English microphone guide](http://127.0.0.1:8070/?lang=en#audioInput)。原有的 `#mic`、`#time`、`#capture` 链接仍可打开相应场景。The original microphone, time and capture links still work.

## 素材 · Assets

展翼图标和应用图标来自 Vorsmate 项目。海岸配图为介绍页生成。Instrument Serif 字体及其 [SIL 许可证](./assets/Instrument-Serif-OFL.txt) 随网页一起分发。The wing mark and app icon come from Vorsmate. The coastal image was generated for this site. Instrument Serif is served locally with its license.
