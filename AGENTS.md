# Volair — 原生 Mac 选择管理

Swift 6 · Swift Package Manager · SwiftUI / AppKit · Sparkle · TIS · CoreAudio · IOKit / SMC。最低 macOS 14。

| 要做的事 | 先看哪里 |
| --- | --- |
| 新增原生插件或修改启停、排序、刷新与配置 | [插件接入](#插件接入) · [各模块行为](#各模块行为) |
| 修改界面、交互或设计规则 | 先读[设计总纲](DESIGN.md#规则归属)。原生应用看[插件布局](docs/design/patterns.md#菜单栏插件的布局与操作规则)和[图标与动效](docs/design/components.md#图标与动效)，两个 Air 宿主看 [Air 设计系统](air/DESIGN.md) |
| 找实现、依赖或专题说明 | [项目地图](#地图)下的模块地图与源文件头 |
| 确定测试范围、构建、重开或验收 | [验证](#验证)。仅改文档时核对内容、链接和差异即可 |

## 产品约定

- 显示名 Volair，仓库名和命令均为 `volair`。1.0.0 起用新分发名。应用、配置、钥匙串、遥控器和风扇助手的旧标识用于升级兼容，历史版本保留原记录。
- 界面用简体中文，产品文案只写本项目功能。引入第三方源码时保留必要的版权与许可通知。
- 不修改其他已安装管理软件的配置，不隐式注册登录项，不自动发布或安装。不覆盖 `/Applications/Vorsmate.app`。
- 用户明确修改的设置即时保存，重载、重启或关机后从本机恢复。界面以真实回读为准，操作意图、执行中、已生效要分开。迟到的结果不得覆盖用户的新操作。
- [设计总纲](DESIGN.md) 统一管理原生应用与 Air 的跨端设计决定。按[规则归属](DESIGN.md#规则归属)选择唯一维护位置，先核对现有实现，验证后再采纳。

## 插件接入

以下注册与布局约定适用于 Volair 原生菜单栏插件。Air 浏览器扩展和 Obsidian 插件的设计见 [Air 设计系统](air/DESIGN.md)，实现见 [Air 地图](air/AGENTS.md)。

| 接入点 | 需要确定的行为 | 实现入口 |
| --- | --- | --- |
| 身份与分类 | 确定稳定 ID、标题、图标、默认分类和顺序。按[入口规则](docs/design/patterns.md#入口怎么选)选择常驻总览、仅异常时显示或独立分类 | [PluginID](Sources/VorsmateCore/Configuration/PluginID.swift) |
| 配置 | 分开定义模块是否启用、功能是否运行。明确旧配置缺字段时的默认值、排序和本机保存范围 | [Preferences](Sources/VorsmateCore/Configuration/Preferences.swift) |
| 注册 | 每个 ID 对应一份登记。关联可用条件、状态变化、分类提示、总览显示条件与视图。视图接收展开状态、面板可见性、配置可用性和交互保护 | [面板注册表](Sources/Vorsmate/Panel/PanelPluginRegistry.swift) · [应用装配](Sources/Vorsmate/Application/AppModel.swift) |
| 生命周期 | 宿主负责启停和面板显隐通知。插件决定何时读取、如何取消、缓存多久、失败后显示什么。停用时立即释放所持资源 | [PluginHost](Sources/Vorsmate/Panel/PluginHost.swift) · [面板](Sources/Vorsmate/Panel/PanelView.swift) |
| 界面与验收 | 复用摘要行、图标和内联卡片。同步更新[插件入口清单](docs/design/patterns.md#插件入口清单)，核对注册、配置保存与恢复、启停和可见性 | [共享组件](Sources/Vorsmate/Panel/PanelSummaryRow.swift) · [配置测试](Tests/VorsmateCoreTests/Configuration/PluginPreferencesTests.swift) · [宿主测试](Tests/VorsmateUITests/Panel/PluginHostTests.swift) |

同一功能在应用、规则、系统适配和测试中沿用相同的目录名。按职责选用已有目标，只为实际需要的层增加文件。跨目标的直接依赖在 [Package.swift](Package.swift) 声明。具体分工见 [Sources 地图](Sources/AGENTS.md)。

### 默认值与兼容

- 初始启用时间对照、输入法、麦克风、播放设备、风扇、一键关机、无人值守授权和防锁屏。其他模块默认停用。三通道管理、无人值守会话和防锁屏功能首次均关闭，风扇交给系统。
- `Preferences` 保持 version 1。缺字段按默认值恢复，新插件的启停与排序保持旧版可读，避免将旧版无法识别的 ID 写入旧枚举数组。加锁核对预期值，原子保存。切换模块先保存，失败时保留原运行状态并报错。
- 「更多 → 功能模块…」管理启停和分类内排序。分别判断模块是否可用、是否启用、功能是否运行、总览是否可见。例如防锁屏初次可见但未开启，窗口拖动正常运行时隐藏。停用会移除入口并收起详情，立即释放监听、定时器、控制与浮层。
- 收起面板保留后台管理。区分打开面板、进入分类、恢复展开项和主动展开。普通重开恢复上次分类和仍可用的展开项，电源操作进行中优先定位电源模块。主图标和右侧固定入口共用一个状态项。固定页独立于总览的分类和展开历史，固定与无人值守显示偏好仅限本机。优先级与跳转见[菜单栏状态](docs/design/patterns.md#菜单栏状态)。

## 各模块行为

### 信息与待办

| 模块 | 数据来源、触发和停止条件 |
| --- | --- |
| 时间对照 | 当地跟随系统，对比时区默认美西（`America/Los_Angeles`），可切换。按所选时刻处理夏令时，双时区游标按编辑地区的实际日长换算。完成后保留换算，关面板复位，不改系统时区 |
| 天气、GitHub 贡献 | 独立启停，信息页显示对应模块时才请求。天气随原请求读取观测地昼夜。GitHub 复用本机 CLI 登录，近一年日历仅在内存缓存，启停与排序单独保存 |
| 自定义信息 | 单个可选模块按来源展示本机 JSON，绑定和次序仅存本机。仅可见时重读，过期隐藏旧状态。不得执行生产者或上传内容。见[接入规范](docs/widgets/README.md) |
| 行情 | 仅展开可见时读取。每个品种在内存保留最近 24 条有变化的报价记录，停用清空 |
| Agent 额度 | 「显示」选择 Codex、Grok、GitHub Copilot 和 Antigravity。仅在展开且可见时并行查询已选来源，离开取消。Antigravity 前后核对当前登录，并核验同帧邮箱和额度。仅身份一致才保留上次成功结果，切号或登录立即撤回旧值并作废在途结果。其他来源缺少可靠账号标识时只显示本次结果。信息页不持久化邮箱与额度，不触发登录或切换。按窗口显示本地重置倒计时，计时不触发新查询 |
| 待办 | 启用后独立成页，面板可见时刷新，停用停止请求。正式版内置双架构 [Apple 提醒事项连接器](docs/updates.md#提醒事项连接器)，首次从待办页打开授权。复用已连接服务，保留旧服务支持的操作。待办显示全部群组、未分组列表和分区，各列表显示未完成数。改名、归类和父子完成复用同一连接器，连接中断时提供恢复入口。实时分区归属只按需申请 Apple 提醒事项的 Stores 目录只读权限 |

### 工具

- **图床。** 本机工具模块默认关闭。开启后处理 Eagle 补收、重试和状态。粘贴直传须单独在 Air 开启，按 Volair 中绑定目标的公开方式处理。私密、隐藏或目标未确认时不自动公开。静态 SVG 校验后按源码内容发布新版，只改当前笔记的同图嵌入，Eagle 单向收录。见[图床与恢复](air/images.md)。

- **Antigravity 账号。** 添加时用官方 `agy login` 和默认浏览器，CLI 接收回调，`agy login --status` 核对邮箱后保存账号及其官方登录凭据。收起面板可继续登录，也可主动取消。用户主动展开账号列表时只刷新当前 CLI 账号一次。打开 Volair 或恢复展开项只显示上次读数。收起列表或面板即取消本次自动查询，不轮询、不自动开浏览器。
- **切换与刷新。** 用已保存凭据同时切换桌面端和新开的普通 `agy`，不重新发起 OAuth 或打开账号选择器。共享登录、CLI 缓存或桌面上次登录写入失败时恢复原文件。分别核对桌面 Settings 和另一个新开 CLI 的邮箱，两项一致才标记当前账号。切换后尝试读取目标额度，失败保留旧值。右键刷新当前账号用本机 CLI，其他账号用各自已登录的官网会话，前后核对官网和邮箱，不改变任何登录状态。
- **小米遥控器。** 独立配套包与宿主同目录，单独取得输入权限。面板可见时临时接管方向、确认和返回键，收起即恢复。RC003 断开时清除电量读数。`volair remote` 读写单个或全部预设，沿用配置锁与原子保存。见[遥控器](docs/remote.md)和[命令行](docs/cli.md)。
- **截图。** 文字识别用 Apple Vision，翻译默认使用 macOS 离线能力。自定义 OpenAI 兼容接口的密钥只存本机非同步钥匙串，不写配置或日志。停用立即注销热键并销毁叠层和贴图窗口。交互见[选区与贴图](docs/design/patterns.md#截图)。
- **窗口拖动与调度中心关窗。** 仅在需处理异常时显示总览入口。拖动需要辅助功能权限，默认 ⌥ Option 配合左键。按下时固定窗口与指针偏移，确认标题栏空白落点后用原生拖动，否则对可移动窗口做有界的位置写入，暂忙后继续跟随最新位置。松键即停，保留修饰键单击与不可移动窗口的原始输入。调度中心按窗口编号执行对应窗口的原生关闭动作，不可确认时隐藏按钮，未保存文稿由应用处理。
- 收藏封面、网盘与清理系统垃圾的依赖和配置见[工具模块](docs/tool-integrations.md)。

### 系统

**设备选择。** 输入法、麦克风、播放设备独立管理，复用确定性的优先级规则。手动选择即锁定，自动模式按顺序选择可用项。新设备不抢占既有顺序，锁定项离线时回退，重连后恢复。支持的[无线麦接收器](docs/wireless-microphones.md)仅在厂商只读状态确认发射器已连接时参与选择。仅插接收器、状态未知或过期时选下一项，保留原优先级和锁定。不以静音、音量或说话停顿判断就绪。

打开面板时刷新设备。短暂切换异常先冷却并保留监听，按 5 / 10 / 20 / 30 秒间隔逐次复查，正常回读即恢复原锁定或优先级。进入恢复状态持续 30 秒才提示，关闭管理或退出立即取消复查。配置与监听失败明确报错。

**风扇。** 先读[风扇控制](docs/fan-control.md)。用户授权的独立助手只释放自己接管的风扇，不自动开启全局诊断解锁。保存固定与增强档位，启动或唤醒时仅在模块启用、助手已授权且无竞争工具时恢复。睡眠、停用或退出时释放控制并保留档位。面板隐藏且无保存或生效档位时暂停主进程轮询。助手未响应时显示待确认，不能用空配置推断自动模式。

- 自动不受自定义阈值干预。曲线只在已核验机型采用独立 PMU tdie 参考温度。Mac16,10 的均衡为 70–95°C、确认 8 秒，增强为 60–90°C、确认 4 秒。分段曲线有限提前、缓慢降速。参数是产品偏好。参考缺失或机型未核验时保持自动，最高核心热点仅监控。
- 增强待命不接管硬件。超过系统当前目标才平滑接管，冷却后释放并保留选择。严重或临界压力、无效温度立即交还系统，增强稳定 10 秒后重新确认升温。失联、退出、故障或外部争抢终止本次控制。
- 固定转速须读数有效、系统压力正常或轻度、目标在硬件范围内。热点超过 90°C 本身不阻止选择或强制退出，触发保护后不自动恢复固定。旧强冷和固定档分别映射为增强和自定义，保持配置兼容。

**防锁屏。** 开启后通过 IOKit 保持空闲屏幕唤醒。停用或退出时释放请求，重新启用或下次启动时恢复保存的开关。

**一键关机。** 十秒倒计时开始时固定勾选的常规应用，跳过自身、Finder、系统基础服务和排除项。收起面板不取消。面板、菜单栏右键或停用模块均可取消未提交动作。先经 AppKit 请求退出，只在启用强制退出时对仍存活的原进程使用 SIGKILL，回读确认。目标未退出时阻止关机或重启。

- 「仅退出软件」处理完勾选项即结束，不修改窗口恢复设置、不释放风扇、不提交系统电源请求。
- 关机或重启按用户选项处理窗口恢复标记。提交前经原连接释放风扇控制，使用 System Events 正常图形关机或重启，让 loginwindow 正常注销。系统事件失败时恢复风扇控制。「跳过」只跳过提前清理，系统仍会退出该应用。

**无人值守授权。** 改动前读[请求处理边界](docs/unattended-auth.md#弹窗处理边界与活动记录)与[实机验证范围](docs/unattended-auth.md#验证范围与已知边界)。密码经本机校验后只存本机非同步钥匙串，不上云，不写入日志、剪贴板或活动记录。续用时不触发系统授权，不绕过 macOS 确认。

- 默认时长 30 分钟。上次确实开启且原截止仍有效（含不设截止）时，应用重开、正常开关机、重启或异常退出后，核验本机密码与已有辅助功能权限再续用。暂不可用时按 2 / 5 / 10 / 30 秒退避，间隔上限 30 秒。锁屏期间等待恢复只检查锁屏状态，不读钥匙串、不核验密码、不启动监听。解锁后继续尝试。锁屏不改变开关，离线与等待期间仍按墙钟到期。
- 主动关闭、保持关闭、到期、密码失效或删除、停用模块均终止续用。默认开启「隐私与安全」「软件权限许可」「密码与通行密钥」「已弹出的请求」，「系统与应用保护覆盖」须单独开启。软件许可须经 `anchor apple` 验签和明确的允许与拒绝语义核对，不回退默认按钮或模拟鼠标。密码与通行密钥只接受已验证的 Apple 授权服务远程控件，另支持系统设置「计划今晚更新」的专用核验，详见[软件更新授权](docs/unattended-auth.md#计划今晚更新)。选项关闭、受阻或未覆盖时留给本人，不伪报成功。
- Apple Watch 与密码并列时只用核实的系统密码选项，手表独占确认留给本人，不自动解锁锁屏。

### 同步与更新

- [iCloud 备份与同步](docs/icloud.md)默认关闭。同步可移植偏好和遥控器键位，设备选择、控制档位、凭据和授权只留本机。按独立版本写入 iCloud Drive，冲突保留原版本供用户选择。
- [应用更新](docs/updates.md)用 `updates` 分支的固定签名 feed，不调用 GitHub API 或 `/latest`。Sparkle 分别验证 feed 与安装包的 Ed25519 签名。忽略旧会话回调，取消与失败可重试，安装前由用户确认，实际安装不强制中断。不修改 `settings.json` 或注销助手。启动一分钟后及每 12 小时检查。检查 20 秒、下载无进展 60 秒、准备 120 秒截止。
- 正式包从验收标签用 `bash scripts/prepare-release.sh vX.Y.Z` 独立构建。主应用使用签名 DMG，1.0.0 另备旧入口兼容 DMG。提醒事项连接器随主应用分发，Air 两端独立安装。按[发布文案与审核](docs/updates.md#发布文案与审核)核对各端变化、附件和完整双语稿。两份签名清单均在 `updates` 分支。

## 地图

根 `AGENTS.md` 是 L1，记录顶级模块、入口和跨模块约定。模块 `AGENTS.md` 是 L2，记录职责、成员、接口和依赖。业务源文件头部的 `INPUT / OUTPUT / POS / PROTOCOL` 是 L3，记录文件契约。

按地图找到实现。结构、职责、接口、依赖、数据或运行入口变化时，同轮核对 L3、L2、L1，只更新受影响部分。运行入口或配置变动同时检查对应 Runbook。

| 路径 | 职责 |
| --- | --- |
| [Sources](Sources/AGENTS.md) | Swift、C 应用目标与系统适配的依赖和职责 |
| [Tests](Tests/AGENTS.md) | 纯规则、系统控制器及原生界面的测试入口 |
| [Resources](Resources/AGENTS.md) | 应用身份、素材与风扇助手注册描述 |
| [scripts](scripts/AGENTS.md) | 开发构建、签名、打包、配置导入和更新 |
| [website](website/AGENTS.md) | 双语静态官网、功能演示、站点构建与独立 Pages 部署 |
| [air](air/AGENTS.md) | Air [网页工具](air/README.md#网页工具)独立启停，首页不加载网页工具。倍速快捷键和图片预览可按网站授权自动运行。[标签页管理](air/README.md#标签页管理)在首页组织当前会话。同站三页归入浏览器原生组和闲置休眠分别开启。macOS 的 [ego lite 专用安装](air/README.md#ego-lite-本机核对)可只读核对已保存分组，确认删除后允许重建。只在获准的后台网页检查休眠。Obsidian 的单栏导航、图片、Git 各自默认关闭，写入与同步共用[笔记库保护](air/INTEGRATION.md)。图床由 Volair 负责公开副本、Eagle 归档、SQLite 任务和工具面板，Air 只负责编辑器交互及笔记写入 |
| [Reminders Connector](docs/updates.md#提醒事项连接器) | 同级独立仓库，提供 Volair 和 Palboo 共用的服务、安装应用与 `rem` 命令 |
| [Sources/VorsmateRemote](Sources/VorsmateRemote/AGENTS.md) | 可选 RC003 插件、后台设备接入、配置写入与听写输出 |
| [Sources/VorsmateRemoteUI](Sources/VorsmateRemoteUI/AGENTS.md) | 菜单栏和独立验收共用的模型、按键名称与快捷键录入 |
| [Sources/VorsmateCore](Sources/VorsmateCore/AGENTS.md) | 数据、优先级、锁定、配置、重试预算与时间换算 |
| [Sources/VorsmateSystem](Sources/VorsmateSystem/AGENTS.md) | 系统适配、通知、切换与回读控制器 |
| [Sources/CAudioListeners](Sources/CAudioListeners/AGENTS.md) | CoreAudio 原生监听句柄，配对注册与移除 |
| [Sources/CReceiverStatus](Sources/CReceiverStatus/AGENTS.md) | 无线麦厂商 USB 接口的限时只读状态流 |
| [Sources/VorsmateFan](Sources/VorsmateFan/AGENTS.md) | 风扇监控、控制规则执行、XPC 双向身份校验 |
| [Sources/VorsmateFanHelper](Sources/VorsmateFanHelper/AGENTS.md) | 单一特权写入者、续期与恢复记录 |
| [Sources/CSMC](Sources/CSMC/AGENTS.md) | MIT AppleSMC 桥、只读键枚举与独立 PMU 温度读取 |
| [Sources/Vorsmate](Sources/Vorsmate/AGENTS.md) | 应用生命周期、插件装配、原生界面与只读检查入口 |
| [Tests/VorsmateCoreTests](Tests/VorsmateCoreTests/AGENTS.md) | 规则与控制器的无硬件测试 |
| [Tests/VorsmateUITests](Tests/VorsmateUITests/AGENTS.md) | AppKit 合成事件的拖动与取消回归、插件启停和面板布局测试 |
| [scripts/build.sh](scripts/build.sh) / [scripts/package.sh](scripts/package.sh) | 构建本机或 Universal 签名应用，打包 DMG，不安装、不上传 |
| scripts/appcast.sh / Package.resolved | 签名更新描述与 Sparkle 依赖锁定，私钥留在钥匙串 |
| scripts/make-icon.swift / Resources/AppIcon* / Resources/StatusIcon.pdf | 展翼应用图标母版、各尺寸导出和同轮廓菜单栏单色矢量标记 |
| Resources/Remote/ | 可选插件元数据、原创 RC003 Blender 模型及正面按键投影 |
| Resources/Info.plist / Resources/Vorsmate.entitlements / Resources/Install.txt | 应用身份、最低系统、版本、系统动作回退声明与双语安装说明 |
| Resources/LaunchDaemons/ | SMAppService 助手注册描述，注册后仍需授权 |
| THIRD_PARTY_NOTICES.md / LICENSES/ | 来源、修改边界与随应用分发的第三方许可 |
| [DESIGN.md](DESIGN.md) | 跨端设计总纲。分为 [Volair 原生应用](DESIGN.md#volair-原生应用)和 [Air 子系统](air/DESIGN.md) |
| [docs](docs/AGENTS.md) | 风扇、授权、遥控器等专题说明与实机验证范围 |
| [.github](.github/AGENTS.md) | macOS 自动检查与 PR 说明模板，不自动发布应用 |
| .swift-format | Swift 代码格式唯一配置，开发与 CI 共用 |
| [README.md](README.md) / [README.en.md](README.en.md) / [CONTRIBUTING.md](CONTRIBUTING.md) / [SECURITY.md](SECURITY.md) | 使用、贡献与私密漏洞报告入口 |

## 验证

### 按影响范围选测试

| 实际改动 | 本地验证 |
| --- | --- |
| 只改说明，不影响运行 | 核对内容、链接和差异 |
| 单个插件内部 | 运行该插件受影响的用例 |
| 共享组件 | 运行组件自身及实际调用它的受影响插件用例，按调用路径判断 |
| 插件宿主、核心架构、影响范围无法可靠界定，或准备正式发布 | 运行全量测试 |

Air 界面与交互按[宿主验收](air/DESIGN.md#按影响范围验收)选择场景。涉及原生应用时，同时检查对应的原生实现。

原生用例先核对范围。定向测试用 `swift test --explicit-target-dependency-import-check error --filter '<匹配表达式>'`，检查预期用例确实执行，未命中就调整筛选条件。全量用 `swift test --explicit-target-dependency-import-check error`。

### 构建与重载

- Swift 改动按仓库 `.swift-format` 做格式检查。应用变化运行 `bash scripts/build.sh`。原生界面或交互有变化时，另按[原生界面验收](docs/design/review.md#原生界面验收)检查受影响的操作和状态。
- 每次运行行为或界面修改完成后，同轮完成隔离验证和日常重载。用 `bash scripts/dev.sh` 增量构建、验签并重开固定路径的开发版，回复前核对实际运行路径与新构建。`--build-only` 仅用于明确要求只构建或隔离调试。
- 开发版使用日常配置和真实设备，停用应用内更新，普通签名校验仍适用。固定路径开发包可显示「登录时启动」，开发验收不操作登录项。启用 `vorsmate.followFanHelper` 时，同次重载同步包内助手并校验实际应答。首次系统授权或撤销授权后由用户确认。

### 实机与隔离边界

- `--inspect` 只读检查真实设备，`--preview` 使用虚构设备和内存配置。需完整复现的硬件测试和所有电源操作验收只用 Mock 或 `--preview`。严禁在测试中触发真实关机、重启或关闭真实运行应用。实体按键等需用户参与的观察可在重载后进行。
- 验收真实菜单栏前先确认运行中的 App 包。用 `session_id=$(uuidgen)` 生成标识，用该包的 `Contents/MacOS/Vorsmate` 执行 `--computer-use-panel begin "$session_id"`，读取最新辅助功能状态再操作。完成或中止都用同一标识执行 `--computer-use-panel end "$session_id"`。保持两分钟自动结束，同一标识再次开始可续期。旧构建的后台重开入口为 `open -g "$app_bundle"`。系统鼠标由用户控制，状态栏实际点按或物理指针移出由用户配合。
- 真实切换前先识别其他管理工具，保留当前选择和配置，不默认关停其他软件。真实插拔、睡眠唤醒、登录启动与签名分发分别记录，不用模拟结果代替。用户设备 UID、个人配置和本机诊断输出只放在忽略的 `artifacts/`，不提交。
