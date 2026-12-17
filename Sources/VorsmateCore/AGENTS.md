# VorsmateCore/

> L2 | 父级: ../../AGENTS.md

- Devices/SelectionPolicy.swift：Channel、Source、Snapshot、SelectionPolicy；单次及 IndexSet 批量插入排序、锁定与未就绪回退，运行时就绪状态独立于持久优先级。
- Devices/ReceiverStatus.swift：无线连接状态帧的流式校验、版本与记录识别、连接 / 断连确认和过期；不读取音量判断就绪。
- Remote/RemoteProfile.swift / Remote/RemoteGestures.swift：RC003 三槽报告、临时面板映射、独立键位存储、Typeless 命名快捷键预设、手势截止时间与互斥触发。
- Remote/RemoteDeviceIdentity.swift：键位接管与只读诊断共用的 RC003 HID 匹配条件与映射标记。
- 遥控器面板协议在 `RemoteEditorState` 中携带可选的设备电量，兼容省略该字段的插件。
- Remote/RemoteApplicationMaps.swift：前台应用的逐手势覆盖、默认继承、按住模式与单项或批量配置编辑。
- Remote/RemoteEditor.swift：按会话隔离的面板导航键、宿主与插件的按键编辑消息、电量有效性校验、实体键反馈、独立菜单栏活动、单手势更新及通用内存预览档案。
- Remote/RemoteHostAction.swift：实体键可选的宿主功能与类型化目标参数，截图动作可选框选后自动复制或翻译。
- Remote/RemoteModifiers.swift / Remote/RemoteVoice.swift：左右修饰键解析、16 kHz 能力识别、独立 IMA ADPCM 解码、语音包超时与既有音频 UID。
- Configuration/PluginID.swift：模块标识、名称、默认轮廓图标、信息（含 Agent 额度）／待办／工具／系统归属和分类内排序规则。待办仅属一级待办分类，旧设备页选择映射到系统。
- WindowDrag/WindowDragModifier.swift：窗口拖动的持久化修饰键、显示名和 Quartz 通用修饰位匹配。
- Tasks/RemindersConnectorRuntime.swift：发现共享连接器、兼容旧配对位置、解析本机地址并定义安装包选择的版本规则。
- Tasks/ReminderTree.swift 兼容新旧 Reminders tree 数据，保留账户、分区、写入权限和原始字段。
- Tasks/ReminderExtras.swift 按列表单独解析图片、顺序和父子关系，未识别的待办不丢弃。
- Tasks/TasksPolicy.swift 负责全部或指定群组的投影和面板摘要。Tasks/TaskOutline.swift 生成群组、未分组列表和分区的父子行，校验账户、缩进、移动和排序目标。
- Power/ShutdownPolicy.swift：关机、重启和仅退出软件的动作与电源命令边界、强制退出 / 窗口恢复偏好、按 Bundle ID 聚合的应用条目与菜单栏倒计时格式化。
- Authorization/UnattendedAuthPolicy.swift：无人值守授权的弹窗分类（常规管理员 / 隐私与安全 / 软件权限许可 / 密码与通行密钥）、自动批准选项（默认全开）、可选截止策略、上次开关选择、状态文案格式化、脱敏摘要与本机有界活动记录存储；不持有或落盘密码。
- Screenshot/TranslationPolicy.swift：截图快捷键与修饰键映射、双引擎、DeepSeek / OpenAI / Ollama 预设、目标语种解析、OpenAI 兼容接口地址校验、文本折行整理与 OCR 同行相邻区块合并。
- Screenshot/ScreenshotAnnotation.swift：截图矢量标注工具（矩形 / 箭头 / 画笔）、Apple 调色板、线宽规格、归一化标注模型与选区命中 / 缩放 / 微调 / 窗口吸附几何计算。
- Configuration/CloudConfiguration.swift：可移植设置白名单、去除设备路径的遥控器方案、iCloud 独立版本、冲突与协调读写；临时目录测试复用相同的读取验证和原子写入。
- Antigravity/AntigravityPreferences.swift：Antigravity 受支持原生 Chromium 浏览器枚举、精确官方来源与 `Google Account:` 邮箱校验，以及仅存本机的邮箱清单与可选的已核验官网位置。读取旧配置时单独校验邮箱，失效的位置不影响账号保留。
- Configuration/Preferences.swift：兼容 version 1 的插件禁用、风扇档位、防锁屏开关、关机偏好、翻译偏好、Antigravity 邮箱清单、独立保存的 Agent 额度开关、隐藏来源与排序与 PreferencesStore。新增插件单独存启停或顺序字段，旧版可继续解码旧列表。目录锁内核对预期值并原子写入 JSON，遥控器配置与导入工具沿用同一锁约定。
- Devices/SwitchBudget.swift：切换间隔与竞争次数上限；由外部单调时钟驱动。
- Fan/FanPolicy.swift：模式、读数、控制配置、温度与硬件范围校验；旧阈值仍作线性配置读取，保留字段和模式编码。
- Fan/FanCurvePreset.swift：均衡 / 强冷的分段曲线与响应参数唯一来源；不访问硬件，不替代系统压力保护。
- Fan/FanCurveController.swift：分档温度平滑、有限升温趋势提前量、原始 / 平滑目标双重确认、接管时系统转速下界、升降速限速与回差释放；只保留内存状态，不由热点强制全速。
- Time/TimeComparison.swift：当地 / 美西的公历时间、时差、跨日与 PST / PDT；默认跟随系统时区，支持注入，LocalDayTimeline 处理 23 / 25 小时当天滑杆。

- Updates/UpdatePolicy.swift：固定签名 feed / 发布页地址、对应官方新旧命名安装包校验与语义版本规则；解析、版本选择和双重验签交由 Sparkle。

- `InformationFeeds/WeatherCity.swift` 保存用户选择的城市及坐标，供天气接口和本机设置共用。
- InformationFeeds/WidgetSnapshot.swift：本机绑定身份、v1 字段与时间校验、过期判定。
- GitHub 贡献模块使用独立的可选开关和顺序字段，旧宿主可继续读取原模块列表。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
