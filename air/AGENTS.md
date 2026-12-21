# Air

父级见 [项目地图](../AGENTS.md)。浏览器扩展与 Obsidian 插件均显示 Air。两个宿主分别构建、安装和升级。

界面与交互先读 [Volair 跨端共用原则](../DESIGN.md#跨端共用原则)和 [Air 设计系统](DESIGN.md)。按任务进入[浏览器扩展](DESIGN.md#浏览器扩展)或 [Obsidian 插件](DESIGN.md#obsidian-插件)，再按[影响范围验收](DESIGN.md#按影响范围验收)。

| 路径 | 职责 |
| --- | --- |
| `src/browser/ui/iris.mjs` | 仅浏览器 Air 使用的鸢尾紫色板，Obsidian 不依赖这个文件 |
| `build.mjs`、`browser-package.mjs`、`install.mjs` | 两个宿主独立构建。按浏览器功能目录选择入口，构建和升级使用同一份文件清单，保留私人收藏与扩展身份 |
| [浏览器工具](README.md#网页工具) · `src/browser/core/` | settings.ts 管理逐项配置和写入锁，shortcuts.ts 处理键码与输入保护，sites.ts 管理授权。dispatch.ts 只操作已核对的标签和文档，page.ts 在隔离环境控制每个功能的挂载、取消和清理 |
| [标签页管理](README.md#标签页管理) · `src/browser/tabs/` | model.ts 只计算临时任务和重复项，controller.ts 核对页面后切换、标记或复用，view.ts 接入首页搜索。preferences.ts 核对可选权限和本机设置，background.ts 协调会话清理和定时器，idle.ts 只检查获准的后台网页。site-groups.ts 判断同站候选，grouping.ts 在单独开启后串行复核、复用或新建原生组，持久化防重摘要。禁止删除普通网页、跨窗移动或改名已有组。测试见 `browser-tabs.test.ts`、`tests/browser/tabs.chromium.mjs` 与 `tests/browser/grouping.chromium.mjs` |
| [ego lite 本机核对](README.md#ego-lite-本机核对) · `src/browser/tabs/saved-groups.ts`、`native-groups/` | 专用安装按配置绑定来源。本机程序仅在内存中读保存记录，以摘要核对，返回是否命中。仅对待新建批次复查，异常时暂停新建。禁止直接在浏览器目录打开数据库、写配置或启动常驻服务。验收见 `tests/browser/saved-groups.ego.mjs` 和 `saved-records.cc` |
| `src/browser/background.ts`、`entries/` | 事件后台核对脚本注册与权限，处理浏览器命令和跨帧调速，按标签显示当前视频倍速。图标与 _execute_action 共用工具栏点击事件。按需入口分别打包，keys 与 hover 只在明确授权并开启后自动运行。keys 允许已授权的子帧独立回报播放器，后台按发送方绑定文档与标签 |
| `src/browser/popup/`、`options/`、`ui/` | popup/bridge.ts 核对触发文档并派发命令，index.ts 管理页内面板，position.ts 计算可见边界，style.ts 定义独立样式。options 管理设置，ui/theme.mjs 提供浏览器统一色板及开关样式，ui 提供控件和倍速图标。保留原首页，功能开关与当前页面是否在使用分开 |
| `src/browser/features/reader/`、`outline/`、`shared/reading.ts` | 本地识别正文、按允许的节点重建内容、排版与大纲切换。宿主在阅读成功后挂载已启用的大纲，自动挂载的大纲随阅读关闭。独立大纲按当前阅读区域切换标题来源 |
| `src/browser/features/speed/`、`pip/`、`shared/video.ts` | 手动操作按需寻找当前视频。speed/memory.ts 单独保存主动选定的全局倍速，keys 仅在获准页面恢复，工具栏按媒体事件回读。画中画用原生视频接口，popup/picture.ts 在面板内直接控制本页小窗的源视频，关闭即释放。图片悬停与取消由 `features/image-preview/` 独立负责 |
| `browser-*.test.ts`、`tests/browser/` | 配置与权限、独立构建、收藏保护、阅读与大纲、视频选择、工具栏和实际文档的隔离验收。`tabs-idle.chromium.mjs` 单独验证真实计时与底层标签编号变更后的恢复 |
| `src/ext-entry.ts`、`src/site-launcher.ts`、`src/site-search.ts` | 空白新标签复用、收藏与当前会话搜索、键盘选择与编辑切换 |
| `src/site-layout.ts`、`src/launcher.css` | 浏览、编辑和拖动预览共用分组、网站、首组布局及响应式列数 |
| `src/site-editor.ts`、`src/site-edit.ts`、`src/group-order.ts` | 在编辑草稿中交换分组和移动网站，处理撤销、键盘排序、网址校验、导出和旧分组顺序键 |
| `src/site-bookmarks.ts`、`site-bookmarks.test.ts` | 初始清单、旧排序、本机快照与跨窗口保存校验，测试空组、同名组、移动和导出 |
| `src/site-field.ts` | 两端共用的指针笔触。字标、底色及动效的适用范围见[两端共用规则](DESIGN.md#两端共用规则) |
| `src/browser-migration.ts`、`migration/export-browser.js` | 复制已验证的旧顺序、导出本机或旧 Hub 的个人收藏 |
| `src/obsidian-plugin.ts` | Obsidian 唯一安装入口，组合各功能并挂载设置页 |
| [笔记库模块契约](INTEGRATION.md)、`src/obsidian/library.ts`、`vault-guard.ts` | 本机隐私与写入互斥、中断恢复、编辑器核对，见 `vault-guard.test.ts`、`library-integration.test.ts` |
| [navigation/](navigation.md) | 单栏树与双击聚焦。model.ts 过滤初始展开目录，outline.ts 计算可见行和树枝，breadcrumbs.ts 负责多级路径与窄栏收纳，view.ts 维护图标、跳转、历史和搜索，menu.ts 处理路径复制，drag.ts 管理手势、预览与原生交接，style.css 负责图标与树线衔接，changes.ts 保护文件操作 |
| [images/](images.md) | index.ts 负责手动入口和程序信任，paste.ts 与 paste-rules.ts 负责粘贴预览、光标定位和恢复，client.ts 核验签名团队或原程序摘要并调用原生服务，svg-editor.ts 处理当前笔记的 SVG 选图与校验预览，workflow.ts 核对现有引用和新版地址，见 paste-images.test.ts 和 images.test.ts |
| [sync/](sync.md) | Git 入口、状态页和系统唤醒监听在 index.ts，icon.ts 统一设置、底栏、窗口和提醒的图标。页面退出或停用时结束会话 |
| `sync/session.ts`、`recovery.ts` | 本机许可、编辑与空闲计时、到期补执行、异常分类和只读复查。见 `sync-session.test.ts`、`sync-recovery.test.ts`。后者与 `sync.test.ts` 共用 `sync-fixture.ts` 的隔离双克隆与裸远端 |
| `sync/git.ts`、`transport.ts` | 本机 Git 命令、短锁与临时错误识别、单轮 SSH 连接复用和瞬时断线的有限读取重试。见 `sync-transport.test.ts` |
| `sync/activity.ts`、`notices.ts` | 本次会话的近期结果、持续失败与超时提醒、状态恢复和停用清理。通知不包含文件名或正文 |
| `sync/engine.ts`、`repository.ts`、`summary.ts` | 用 macOS 卷 UUID 与仓库目录身份核对目标，同库互斥、双向合并、临时索引与中文提交摘要、远端回读和旧许可升级。见 `sync.test.ts`、`sync-session.test.ts` |
| `sync/conflicts.ts`、`merge.ts` | 普通 Markdown 冲突分块、原始合并校验与限定索引的合并提交，见 `sync.test.ts` |
| `sync/choices.ts`、`conflict-view.ts` | 局部高亮、分段选择、内存草稿、整篇预览和确认入口，见 `merge-draft.test.ts`、`sync-session.test.ts` |
| `src/obsidian/features.ts`、`src/obsidian/config.ts` | 功能注册与独立启停、命令和事件清理、按库串行写入配置 |
| `src/obsidian/settings.ts`、`src/obsidian/design.ts`、`src/obsidian.css` | 原生单行设置和图标按钮，直接继承宿主主题与明暗模式 |
| `obsidian-theme.test.ts`、`tests/obsidian/theme.mjs` | 检查宿主变量没有被重写，在 Obsidian 内验证明暗、交互状态和保留色 |
| `src/obsidian/home.ts`、`src/obsidian/home-view.ts`、`src/obsidian-room*` | 启动与新标签策略、首页导航、房间排序与动效 |
| `src/obsidian-room-model.ts`、`src/obsidian-room-field.ts`、`room-model.test.ts` | 房间投影与阻尼回位，和浏览器共用 `src/site-field.ts` 的局部笔触。验证不同帧率、拖放及关闭后的清理 |
| `src/atlas/index.ts`、`src/atlas/catalog.ts`、`atlas.test.ts` | 首页真实目录、即时可见计数、搜索定位与分页。点击时核对对象，避免同名误开 |
| `src/atlas/navigation.js`、`src/atlas/style.css`、`src/atlas/renderer.js`、`assets/atlas/` | 导图排布、星轨与流光、地球和月球的本机渲染与贴图署名。验收跨层回退、窄栏、明暗切换和隐藏暂停 |
| `src/obsidian/orbit-index.ts`、`src/obsidian/orbit-data.ts`、`orbit.test.ts` | 按库保存的本机隐藏路径、个人空间普通目录例外及目录更新事件。目录模式不维护最近文件快照。旧关系图组件不在星轨首页加载 |
| `src/obsidian-native-drag.ts` | macOS 原生文件拖出，供 Air 单栏和首页使用。其他文件侧栏保留模式切换 |
| `src/obsidian-web.ts` | 按笔记库启用幕布和 Cubox 网页入口，复用各自的持久会话和标签 |
| `src/obsidian/shortcuts.ts` | 侧栏、笔记标题栏和右键菜单的命令选择、挂载和目标笔记校验。与图片模块通过 `file-actions.ts` 向单栏菜单提供作用域内的操作 |
| `src/obsidian/image-zoom.ts`、`src/obsidian/image-size.ts` | 图片滚轮手势、编辑和阅读视图的引用定位与尺寸写入 |
| `src/obsidian/outline-title.ts` | 按大纲所绑定的笔记判断篇名，保留章节跳转，视图关闭或停用时撤回过滤 |
| `src/obsidian/selection-toolbar.ts`、`src/obsidian/selection-tools.ts` | 编辑选区浮层、格式命令、文字颜色与跨行定位。沿用宿主 CodeMirror 实例 |
| `src/obsidian/code-reader.ts`、`src/obsidian/code-format.ts` | 文件扩展名关联、只读 CodeMirror 视图、Prism 语法着色与独立代码行号。验收启停、冲突、长文件和源文件不变 |
| `src/obsidian/note-tools.ts`、`src/obsidian/markdown-blocks.ts` | 粘贴事件、排版命令、受保护区域、预览确认与单次编辑事务。只处理当前编辑器 |
| `src/obsidian/paste-cleanup.ts`、`src/obsidian/note-format.ts`、`note-tools.test.ts` | 8 条粘贴清理和 6 条排版规则，验证属性值、非空白字符、保护范围及实际变更与预览一致 |
| `src/obsidian/toolbar-glass.ts`、`src/vendor/liquid-glass.ts` | 选区工具栏的共用玻璃、资源释放及外部着色器。验证明暗背景、停用、滚动、降级和构建包中的许可 |
| `obsidian.test.ts`、`migration.test.ts`、`image-size.test.ts`、`selection-tools.test.ts` | 独立启停、资源清理、失败回退、并发保存、标签复用、迁移、命令目标、图片缩放与选区浮层回归测试 |
| `migration/obsidian.mjs`、`install.mjs` | 迁移笔记库设置、工作区与已知命令快捷键，写入前备份并保留恢复入口 |

网页工具之间禁止直接导入业务实现，只有入口负责装配。共享能力不得反向依赖具体功能。个人收藏、配对凭据、笔记库和测试宿主用户目录只留在本机。发布包只分发源文件列出的默认网址。修改宿主配置或迁移契约时核对本页及 [安装说明](README.md)。
