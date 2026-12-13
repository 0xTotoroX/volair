# Air 日月纹理

`maps.json` 包含四份内嵌在 Obsidian 插件中的纹理（MIME 子类型与 Base64 数据）。显示时在设备上采样，不联网。

- `land` 和 `cloud` 来自 [Solar System Scope — Earth Day Map 与 Earth Clouds](https://www.solarsystemscope.com/textures/)，基于 NASA 的 Blue Marble，采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。原图转为 WebP，云图缩至 1024 × 512，运行时调整光照、大气和云层效果。
- `albedo` 和 `height` 来自 [NASA’s Scientific Visualization Studio — CGI Moon Kit](https://svs.gsfc.nasa.gov/4720/)，Ernie Wright，基于 LRO 的 LROC 和 LOLA 数据。使用 2K 月面颜色贴图（转为 WebP）和 1K 高程图，运行时加入明暗和地形起伏。

地球以本机 UTC 偏移对应的参考经度为起点。速度和照明均为艺术演示。
