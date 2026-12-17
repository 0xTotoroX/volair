# VorsmateCoreTests/

> L2 | 父级: ../../AGENTS.md

- Remote/RemoteApplicationTests.swift：应用覆盖与继承、旧配置升级与并发写入、禁用动作与原生键、连发节奏和切换时中止。
- Remote/RemoteConfirmTests.swift：13 个实体键报告、单击 / 双击 / 长按互斥与临界时间、独立配置冲突保护、面板单手势修改和过期编辑拒绝。
- Devices/PolicyTests.swift：优先级、拖动上下 / 批量 / 边界、锁定重连、输入源、重试预算及配置保护；ControllerTests 验证三通道拖动单次保存、生效、无效移动不保存及失败重试不改锁定。
- Devices/ControllerTests.swift：三通道通知合并和稳定回读；以可控等待验证切换、冷却退避、无通知自动恢复、持续异常提示、成功后争抢限频、手动覆盖与取消复查；保留保存恢复、只读刷新、当前设备锁定与监听失败验证。
- ImageHost/：ImageHostTests.swift 验证签名与回读。ImageServiceTests.swift 验证静态 SVG 校验和多版本发布、公开副本、归档失败、数据库重开、暂停、去重与临时数据清理。
- Devices/AudioSnapshotTests.swift：模拟读取期间的设备回连，验证有界复核与不一致快照拒绝。
- Devices/ReceiverTests.swift：状态帧校验 / 分包 / 版本 / 同长度非状态包、静音无关、连接确认与过期、优先级 / 锁定回退及序列号匹配；ControllerTests 补充实际规则到驱动选择的回归。
- Fan/FanTests.swift：旧数据兼容、固定在高热点 / 正常压力下可选可持续、压力和读数异常保护、自动不受热点干预、参考温度独立、待命无拥有权、拒绝请求保留原模式、重新确认、外部争抢、责任失败与租约恢复。
- Fan/FanCurveTests.swift：两档持续中负载的实际差异、有限趋势提前量、小波动不变速、短脉冲不接管、系统目标下界、分档升降速、冷却释放及采样 / 时钟边界。
- Time/TimeComparisonTests.swift：可注入的当地时区、非整点 / 反向 / 零时差、独立夏令时、跨年以及 23 / 25 小时滑杆边界。

- Updates/UpdateTests.swift：语义版本、对应官方新旧安装包命名匹配与外部域名 / 仓库、协议、路径和异常版本拒绝。

- Configuration/MissionControlOrderTests.swift：0.7 三个新增模块的排序和开关往返、0.6 可解码字段与启动时无损修正早期开发版配置。
- Configuration/PluginPreferencesTests.swift：旧版配置默认回退、新字段原子保存往返 / 冲突、可选插件的独立开关及模块顺序（含无人值守授权、截图、待办）。
- WindowDrag/WindowDragTests.swift：用合成事件和内存窗口验证普通输入透传、点击与轻微抖动、标题栏预读的 350 毫秒到期边界与遮挡复核、初始抓取点和提前松手、跨坐标拖动、暂忙恢复，以及松键和停用取消重试。
- Tasks/TaskOutlineTests.swift 覆盖全目录、未分组、搜索、层级和跨账户拒绝，使用模拟响应核对移除与移动。
- Tasks/TasksPolicyTests.swift：runtime.json 解析 / 离线回退、Reminders tree 投影与只读标记、codex:// 校验和 Mock Hub HTTP 客户端测试。 包括可选字段损坏、顺序与子项合并、原生请求失败后继续普通操作。
- CoverArchive/MusicCoverArchiveTests.swift：Eagle 预检、分页去重、互斥、原字节及延迟入库回读回归。
- MoleCleanup/MoleCleanupTests.swift：验证默认清理命令、空间回执、异常退出和旧配置兼容。
- OpenList/OpenListClientTests.swift：本机命令参数、挂载状态解析、安全拒绝及网页地址校验。
- Screenshot/TranslationPolicyTests.swift：快捷键校验、语种解析、DeepSeek 预设与 OpenAI 地址校验、旧配置兼容解码、OCR 区块合并、选区几何与标注合成渲染、预览保存及 Mock 批量翻译测试。
- Power/ShutdownTests.swift：Mock 验证仅退出软件不改窗口设置、不触发风扇与电源操作、倒计时与取消、清理与回读期间取消、批量排除、固定应用范围、退出顺序、终端强制退出回读 / 超时和等待回执防重。
- Authorization/UnattendedSoftwareUpdateTests.swift：模拟计划今晚更新的提示、进程身份、选项、控件变化和提交复核，排除立即安装与移除安全改进。
- Authorization/UnattendedAuthTests.swift：区分手表独占、手表与密码并列和普通提示，模拟按钮延迟、窗口变化、提前完成和取消，内存替身与可注入时钟验证首次默认关闭、跨重启/关机/异常退出在原截止时刻内自动续用与离线过期关闭、条件暂不可用保留意愿重试与防重入、手动关闭/保持关闭/密码失效删除/模块停用不再自动续用、可选截止的落盘与状态文案、锁屏保持与到期 / 失效核对、受阻不伪装批准、密码变更 / 删除、活动记录脱敏往返与停用清理。
- Fan/FanCommandTests.swift：助手关机 / 重启固定无参数命令、额外载荷和未知动作拒绝。
- Fan/FanConnectionTests.swift：使用匿名 XPC 验证在途请求遇到两端断连时收到错误，同一客户端可重连读取。

- `InformationFeeds/AgentQuotaTests.swift` 检查显示来源过滤、四类来源的剩余比例、重置时刻、周期、缺项和耗尽，以及 Grok 周期省略用量与明确数值的区别。仅设 `VOLAIR_VERIFY_AGENT_QUOTA=1` 时实机查询本机可用来源。
- `InformationFeeds/WeatherMarketTests.swift` 验证天气、可选昼夜标志和行情解码、来源日期以及缺价行为。
- `InformationFeeds/GitHubContributionsTests.swift` 使用内存 GraphQL 样例校验星期、贡献量和强度。
- InformationFeeds/WidgetSnapshotTests.swift：校验时区与过期边界、七日连续、非法字段、文件替换及本机绑定不进入云端。
- `AntigravityQuotaClientTests.swift` 验证当前 `agy` 额度解析、分段输出提前回读与 CLI 定位。`AntigravityAccountQuotaTests.swift` 核对原生读数归属、交叉校验失败与另一账号回退，可用 `VOLAIR_VERIFY_NATIVE_QUOTA_EMAIL` 逐项验本机额度。`AntigravityWebQuotaParserTests.swift` 与 `AntigravityWebQuotaClientTests.swift` 用离线替身与 `osacompile` 验证官方来源与邮箱校验、四项百分比解析、专用标签页隔离刷新、瞬态 origin 探测、持续 busy/缺组/缺窗口拒收、运行态回退与脚本编译安全。
- `AntigravityAccountSwitchTests.swift` 用虚构账号覆盖共享钥匙串写入、桌面缓存合并、原子替换、重载冷却和失败回滚。`AntigravityDualIdentityVerification.swift` 与 `AntigravityDualIdentityVerificationTests.swift` 复用正式桌面身份读取器核对 Settings 与新开 CLI，并提供由 `VOLAIR_VERIFY_ANTIGRAVITY_EMAIL` 触发的只读实机检查。

- CloudConfigurationTests.swift：用真实临时文件模拟两台 Mac，校验并发冲突、恢复旧快照及本机数据保留。测试不需要系统 iCloud 文件协调服务。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md

- Remote/RemoteVoiceTests.swift：协议、解码、语音首包及断流、原输入优先级以及左右修饰键的回归。

- Authorization/VolairGoogleSessionStoreTests.swift 覆盖两份旧版 Volair 会话按邮箱隔离和单独移除。
