# VorsmateSystem/

> L2 | 父级: ../../AGENTS.md

- ImageHost/：ImageService.swift 调度任务与双端确认，ImageIndex.swift 保存 SQLite 状态，StaticSVG.swift 校验可原样发布的静态 SVG，PublicImage.swift 为位图去除隐私元数据，EagleArchive.swift 绑定并核验本机图库。ImageHost.swift 负责格式和签名，ImageStore.swift 负责本机钥匙串与存储，ImageNetwork.swift 限定网络目标、大小和时间。见[连接限制](../../air/images.md#可处理的内容)。
- Devices/SourceDriver.swift：主线程驱动协议与可见的系统错误。
- InformationFeeds/WidgetFile.swift：只读本机普通文件、限长、错误延迟重试和脱敏反馈。
- Devices/InputSourceDriver.swift：TIS 输入源枚举与切换；输入源和工作区通知。
- Devices/AudioDeviceDriver.swift：CoreAudio 输入 / 输出枚举与写入、插拔期间有界复核；配对管理音频监听，并为输入通道附加 USB 接收器及 RC003 插件的就绪状态。
- Devices/ReceiverMonitor.swift：后台串行读取厂商接口，按 USB 序列号匹配音频 UID；有界读取、断连重开、过期回退和停止清理，不写接收器设置。
- Devices/ChannelController.swift：ObservableObject 运行时；选择与拖动松手单次保存、合并连续通知、无变化回读不重复刷新界面、冷却重试与持续异常反馈；保存失败保持原策略，停用取消复查并拒绝迟到通知，保留只读刷新与配置重载。

- Power/KeepAwakeController.swift：保存并恢复防锁屏开关，按模块生命周期管理亮屏断言和空闲活动，停用与退出时保留偏好。
- Power/ShutdownController.swift：十秒倒计时、批量选择保存、开始时固定待退出进程、收起面板继续执行、取消后复位、强制退出有界回读。仅退出软件完成后直接结束，关机与重启另走系统提交。
- Power/ShutdownDriver.swift：常规应用枚举、退出前资格复核、温和退出与 SIGKILL 强制退出、原进程内核存活回读、CFPreferences 窗口恢复设置与 ByHost 列表清理、仅关机与重启允许调用 System Events、权限错误归类及纯内存预览。
- Authorization/SoftwareUpdateAuthorization.swift：仅核验系统设置与软件更新扩展共同承载的「计划今晚更新」请求，提交前复核原控件，结果交给驱动确认。
- Authorization/UnattendedAuthCredentials.swift：本机非同步钥匙串密码存储、OpenDirectory 本地口令核验及内存 / 固定值测试替身。
- Authorization/UnattendedAuthAccessibility.swift：Apple 进程签名核验（`anchor apple`）、有界 AX 弹窗 / 嵌套弹层遍历、Apple Watch 和密码并列提示识别、软件权限许可弹窗识别、焦点远程控件归属查询、窗口存活判定与受控键盘提交辅助函数。
- Authorization/UnattendedAuthDriver.swift：无人值守授权事件监听（含系统管理员弹窗、隐私与安全、应用软件权限许可及通行密钥 / Apple 密码内嵌远程验证服务）、开启时补查、审批流程协调、Apple Watch 可选时的原生密码确认与取消、控件所属进程验签与内存预览驱动。
- Authorization/UnattendedAuthController.swift：无人值守会话状态与后台凭据验证；重开/重启或异常退出后保留开启意愿与原绝对截止时刻，离线到期自动关闭，未到期且凭据与辅助功能权限就绪时自动续用并防重入、条件暂不可用或锁屏等待时保留意愿并以独立 2/5/10/30 秒退避任务低频检查（锁屏期间不读钥匙串/不核验/不监听，解锁后自动续用）、可随时保持关闭或取消待开启、按选项持久化并路由自动批准或保留本人确认、可选截止定时、锁屏状态保持与到期 / 失效核对、密码失效自动停用及脱敏活动记录。
- Screenshot/TranslationDriver.swift：ScreenCaptureKit 桌面快照与 CGWindowList 窗口矩形采集、录屏权限预检 / 引导、Vision 带位置框 OCR 区块提取、剪贴板图文读写、PNG 保存面板与离线预览替身。
- Screenshot/SceneImageRenderer.swift：屏幕选区像素裁切、局部背景 / 前景对比色采样、原场景文字回填与矢量标注叠加合成图像。
- Screenshot/TranslationService.swift：本机非同步钥匙串 API 密钥存储、NaturalLanguage 语种判断与 OpenAI 兼容批量翻译客户端（支持网络替身）。
- WindowDrag/WindowDragMonitor.swift：会话级鼠标与修饰键监听、辅助功能权限状态和停用释放，预览使用内存。
- WindowDrag/WindowDragEventTap.swift / WindowDrag/WindowTitleDrag.swift：独立事件线程和标题栏坐标换算，每次手势配平标题栏按下与松手，连续移动直接传递。
- WindowDrag/WindowDragGesture.swift：按下时预读目标，聚焦窗口在系统报告拖动时预按已复核的空白标题栏，并传递首个移动采样以固定抓取点。微动松手恢复原点击，确认拖动后按原偏移跟随；辅助功能回退合并移动、暂忙重试，松键或停用取消。
- WindowDrag/WindowDragTarget.swift：WindowServer 窗口命中、核对同一窗口的空白标题栏落点与可移动性，兼容回退区分暂时通信失败和窗口不可移动。
- Tasks/TasksHubClient.swift 每次访问时查找当前用户的共享提醒事项连接器，使用本机地址、原状态核对和可重试的创建标识。待办读取附带健康接口报告的可选构建号。
- Tasks/ReminderOperations.swift 封装带版本或原图片集合的原生请求与回执。Tasks/TaskWrites.swift 复用配对连接，提交目录、归类、完成和文字修改，核对写入前快照与返回身份。
- CoverArchive/MusicCoverReader.swift：读取 Apple Music 当前或选中曲目的元数据与原始封面。
- CoverArchive/MusicCoverArchive.swift：Eagle 回环传输原图、分页去重与入库回读，支持预检及互斥写入。
- OpenList/OpenListClient.swift：本机连接器的固定操作、挂载状态、OpenList 回环首页与 rclone 登录地址校验。
- MoleCleanup/MoleCleanup.swift：调用本机 Mole 默认系统清理、跨进程互斥与空间回执。
- LocalTools/LocalToolProcess.swift / LocalTools/LocalHTTPRedirectGuard.swift：可替换的本机进程、标准输入管道与回环 HTTP 边界。只读命令可选择随任务取消并终止本次子进程。
- LocalTools/AntigravityCLILogin.swift 启动并保留官方登录进程，读取 CLI 实际邮箱。LocalTools/AntigravityAccountQuotaClient.swift 核对 CLI 状态栏的邮箱、账号实际提供的额度与本次 usage 的读数。两次官方请求之间五小时重置时间允许滚动偏差，超过 300 秒才拒绝。主动展开账号列表、登录或切换完成后单独发起本机查询。并行读取 usage 与新开 CLI 的状态栏，等待 usage 对应的窗口齐全且邮箱与读数均匹配后才采用。手动刷新可以共用在途本机查询，其他账号通过手动刷新读取各自官网。LocalTools/AntigravityQuotaClient.swift 收到本机 `agy usage --json` 完整成功回包即返回，进程收尾不阻塞读数。LocalTools/AntigravityCLIIdentityClient.swift 通过会话级 `--settings` 与 `statusLine` 回调只读获取新开普通 `agy` 的实际登录邮箱，结束时仅终止自身创建的子进程 PID。LocalTools/AntigravityWebQuotaClient.swift 在需要使用官网额度时查询对应账号。AntigravityBrowserAppleEvents.swift 创建与清理专用标签页，AntigravityQuotaPageScripts.swift 操作该标签页上的官网界面，AntigravityWebQuotaParser.swift 校验邮箱及两组四项额度。缺少已核验的官网位置或位置过期时，按目标邮箱打开专用标签页，核对页面实际邮箱后才采用读数。
- LocalTools/AntigravityAccountSwitcher.swift：复用各账号已完成的一次官方 `agy login`，按邮箱保存到 Volair 专用钥匙串。切换时更新官方 `gemini`/`antigravity` 共享登录、CLI 缓存与桌面上次登录，重载桌面语言服务后独立核对新开 `agy` 与桌面 Settings 邮箱。切换与重载前校验桌面冷却，写入失败或重载前遇到冷却时恢复先前登录。LocalTools/AntigravityDesktopIdentity.swift：无缓存读取桌面 Settings 账号按钮，并在 Settings 未打开时通过 AX 在后台打开，不激活桌面应用。
- Screenshot/GlobalHotKeyCenter.swift：Carbon 全局截图热键线程安全注册与停用注销，附预览空实现。
- Remote/TypelessRecovery.swift：系统进程、事件监听、修饰键与遥控接管回读；提供简明诊断摘要、保存完整快照并提供 Typeless 的正常退出和打开操作。

适配器不录音、不监听按键；测试通过 SourceDriver 替身驱动控制器。

- `InformationFeeds/AgentQuotaClient.swift` 先过滤本机隐藏的来源，再检测并只读可用 CLI 的当前额度，Antigravity 在查询前后读取当前邮箱，复用账号页的 CLI 用量与状态栏同帧校验，保留模型组、窗口和原始重置时刻，Copilot 通过 gh，Grok 只将已登录的 xAI 会话用于固定官方额度地址，禁用重定向，不续签。仅对有效统一周周期省略用量且无冲突字段的情况标记估算值。 `InformationFeeds/CodexQuotaReader.swift` 通过短时本地 app-server 管道查询限额，不启动对话。
- `InformationFeeds/WeatherMarketClient.swift` 从 Open-Meteo 查询城市、天气代码和观测地昼夜，从 Nasdaq、CoinGecko（BTC/USD）和 ExchangeRate-API 独立读取带时间的报价。读数支持相等比较，便于界面跳过重复更新。
- `InformationFeeds/GitHubContributionsClient.swift` 通过本机 GitHub CLI 当前登录的账号读取可比较的 GitHub GraphQL 贡献日历，样例与错误可脱离网络验证。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md

- Authorization/VolairGoogleSessionStore.swift 兼容旧版 Volair 的 Google 钥匙串记录，保留按邮箱读取、移除和恢复。
