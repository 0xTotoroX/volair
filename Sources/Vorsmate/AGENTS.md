# Vorsmate/

> L2 | 父级: ../../AGENTS.md

- ImageHost/：PhotoPanel.swift 注册「工具 → 图床」，处理本机配置、显式上传和补收。ImageHostCLI.swift 在主实例前分流 image-host，接收版本化请求与本机设置命令。
- Application/AppMain.swift：NSApplication、原生编辑与关闭窗口快捷键、NSStatusItem / NSPopover、一键关机与无人值守授权菜单栏常显及右键快速操作、显隐与实例检查；开发版标记及同路径实例交接，兼容现有检查、预览（含 `--preview-translate-window`）和面板入口。
- Application/AppCLI.swift：同一路径、同一登录用户的本机命令入口，复用运行实例的模块、偏好、设备与动作控制；遥控器 CLI 写入后让配套插件重新读盘。
- Panel/PanelAutomation.swift：向同一路径的运行实例发送开始 / 结束命令，管理自动化保持和两分钟超时。
- Application/DevelopmentFanHelper.swift：固定签名开发包的助手移交、系统登记与应答进程路径核对。
- Panel/PanelDismissal.swift：鼠标离开约半秒收起，原生菜单跟踪和受保护的编辑期间暂停自动收起；编辑结束后从指针实际移动开始重新判定，键盘与自动化有独立保护。仅面板可见时观察。
- Panel/BrandIcon.swift：加载包内的单色海鸥矢量图，菜单栏使用 26 × 18 点模板图像增强可读性，面板顶部居中使用 42 点模板图像；开发裸程序无资源时回退到字母符号。
- Panel/StatusFeedback.swift：合成菜单栏优先级，管理收音指示、按模块确认的短时回执和进行中状态。电源过程提供直接定位，其他状态有独立的右键查看入口。
- Application/AppModel.swift：应用组合、配置更新与冲突保护、面板呈现后刷新，收起时解除界面观察，退出时停止管理。关机前释放已授权助手，失败时恢复风扇档位。开发版沿用设备与偏好，支持固定包路径的登录项管理。
- Application/CloudSyncModel.swift：iCloud 授权和 30 秒检查，应用设置、遥控器分别同步。
- Application/PreviewOptions.swift：统一解析内存预览的主题、模拟内容和初始页面，普通启动不应用预览开关。
- Panel/PanelView.swift：固定分类导航，重新打开时恢复上次分类和仍可用的展开项，对各页测高并同步原生弹层。空间不足时只定位展开区首行，支持模块拖动与面板级详情。
- Panel/PanelPluginRegistry.swift：每个模块在同一条登记中提供启停、可用性、观察信号、分类指示与总览入口，后台模块可仅在异常时进入总览。面板生命周期由 PluginHost 管理。
- Panel/PluginReorderList.swift：总览的标题拖动与目标反馈，同分类移动通过现有顺序保存。
- Panel/PluginOrderManagerView.swift：更多菜单中的「功能模块…」页，各分类共用标题和边框，按组管理启停与顺序；待办分组只管理启停。
- Panel/CloudSyncSettings.swift：更多菜单同级页，显示 iCloud 同步状态、手动同步、目录和版本恢复。
- Panel/ShortcutSettings.swift：与「功能模块…」同级的「快捷键…」页，编辑截图与窗口拖动触发键并提供 Typeless 检查。
- Devices/ChannelView.swift：三通道共用模式和单份选择 / 拖动列表装配，8 项及以内完整展开，超过 8 项以 7.5 行（330pt）露半行暗示滚动；不显示排序入口或移动图标，等待与错误反馈保留。
- Devices/SourceList.swift：AppKit 无滚动条隐式滚动列表桥（`SilentScrollView` + `ZeroScroller` 锁定 `.overlay` 且零占位宽度），三点起拖、预览让位、松手一次保存；取消 / 外部配置变化回滚、关闭清理、边缘滚动、点击与键盘选择分离。
- Devices/SourceRow.swift：原生行内容、离线状态 / 移除、辅助动作和可中断弹簧；轻微抬起，系统减少动态效果时停用动画。
- Panel/PanelSummaryRow.swift：共用交互动效（PanelMotion）、总览摘要行（PanelSummaryRow / PanelActionSummaryRow）、固定的标题与图标、独立行内按钮、12 点摘要与详情文字共用的透明度过渡，以及分组卡片（PanelSectionCard）、左框对齐图标列、上沿原位淡入淡出的内联展开卡片（PanelInlineCard）与内联提示（PanelInlineNotice）。
- Fan/FanModel.swift：保存全档位、启动 / 唤醒恢复、睡眠与关机前释放 / 唤醒或关机失败恢复、空闲停轮询；后台读数不切换界面忙碌态，成功回读清除读数故障并保留操作错误，串行请求与代次检查防止停用后的迟到接管。
- Fan/FanModelDriver.swift：真实 SMC / XPC / SMAppService 与内存预览的可替换边界，支持无硬件模型测试。
- Remote/RemotePanel.swift：在工具页向下展开遥控器键位矩阵，按格编辑单击、双击和长按，动作选择区在当前行下固定高度，按用途分组单列展示并原位切换，可按名称选择 Typeless 快捷键预设。保存成功后收起，连发归入长按格，机身图片连续放大并移到中央后可按热区选键。
- Remote/RemoteCompanion.swift：面板打开后在后台复核同目录配套应用，启动子进程前再次验签。按模块开关管理子进程，面板显示时读取当前方案和配置回执；传递连接与语音就绪状态。遥控器总览行的「预设」统一管理方案和动作选择、录键及对话框的交互保护。
- Remote/RemoteHostActions.swift：将已验签插件的宿主动作交给现有模块控制器，复用设备校验、权限与关机取消流程，等待控制器回读再回显结果。
- Remote/RemoteCLI.swift：列出预设、回读生效键位与应用覆盖，解析并一次应用单预设或全预设的手势和连发修改。
- 遥控器摘要就绪时显示电池图标、插件回传的百分比和生效预设，等待或异常时显示相应提示。展开区从机身图或键位矩阵开始。
- Screenshot/TranslationModel.swift：截图工作流状态机，编排全局截图热键注册、普通截图与框选即复制或翻译、矢量标注、按需 OCR／双引擎翻译回填、图片保存与桌面贴图生命周期。
- Screenshot/ScreenshotOverlayWindow.swift：协调全屏截图窗口、工具条与桌面贴图，直接复制模式结束后将焦点还给原前台应用。
- Screenshot/TranslationSceneSession.swift：面板和叠层共享的截图选区、标注、译文图层状态与合成图像缓存。
- Screenshot/TranslationPanelView.swift：总览的「截图」按钮、就地展开的双引擎预设、密钥与语种设置。
- MissionControl/：独立输入线程配对鼠标事件，主线程按窗口编号限时核对缩略图、显示关闭按钮。拒绝关闭后可原地重试，授权生效后自动启动监听。
- WindowDrag/WindowDragSectionView.swift：工具分类中的窗口拖动摘要行、监听异常和辅助功能授权入口。
- CoverArchive/CoverArchiveSection.swift：收藏封面的模块登记、显式收藏入口和回执。
- MoleCleanup/MoleCleanupSection.swift：默认清理、重复提交拦截、面板与菜单栏进度和回执。
- OpenList/OpenListSection.swift：网盘模块登记和挂载反馈；右侧菜单共用启停、OpenList 和 rclone 入口。
- Antigravity/AntigravitySection.swift 管理本机邮箱列表、切换与逐行刷新。展开时显示上次已核对的额度。右侧「添加」通过系统默认浏览器打开登录页，由官方 CLI 接收回调，核对邮箱后入列。登录和切换完成后从本机 CLI 取额度，其他账号的官网读取由右键「刷新额度」触发。等待登录期间可收起面板或点同一位置的「取消」。右键邮箱可刷新额度或移除该账号，悬停邮箱查看上次读取时间与来源。最右一格显示切换双箭头或双端核对后的勾。桌面端冷却时按实际时间倒数，结束后恢复切换入口。测试模式使用内存样例。Antigravity/AntigravityQuotaHistory.swift 按邮箱保留最近核实的读数，移除账号时一并清理。Antigravity/AntigravityQuotaGrid.swift 在额度双环的圆心显示模型组，右侧对齐 5h、7d 读数，缺项保留窗口位置。
- Tasks/TasksModel.swift 根据清单写入权限管理新增、改名和完成，处理改名冲突、连接和显式升级。停用时取消轮询与在途请求。
- Tasks/TasksConnectorSetup.swift 核验内置与共享安装应用，选择可用且构建号合适的应用交由 macOS 打开。
- Tasks/TasksView.swift 在一级待办分类内直接显示项目清单。可写清单提供行内新增、改名和勾选划线反馈，并尊重减少动态效果设置。
- Screenshot/SystemTranslationBridge.swift：macOS 15+ Apple `Translation` 框架 `.translationTask` 离线批量翻译桥接与离线预览替身。
- Screenshot/ScreenshotOverlayWindow.swift：全屏框选与浮动贴图协调器（OverlayKeyWindow、ScreenshotOverlayController）。
- Screenshot/ScreenshotCaptureCanvas.swift：全屏窗口吸附框选画布、三分线与实时矢量标注绘制（CaptureCanvasView）。
- Screenshot/ScreenshotOverlayToolbar.swift：Liquid Glass A2 纯图标工具条、矢量图标绘制与玻璃修饰器（SceneOverlayToolbarView）。
- Screenshot/ScreenshotPinnedSticker.swift：支持多图独立滚轮缩放、透明度调节与悬停操作条的桌面贴图窗口（PinnedStickerWindow / PinnedStickerContent）。
- Remote/TypelessRecoveryPanel.swift：快捷键页的 Typeless 检查摘要、日志写入、按需确认恢复及有时限的正常退出流程；预览用内存替身。
- Panel/PluginHost.swift：内置与可选插件生命周期协议、注册表、幂等启停、按显隐变化分发刷新与开关持久化失败保护；时间资源随视图启停。
- Power/KeepAwakeView.swift：系统分类的防锁屏开关，操作已保存的偏好并回读电源状态与失败。
- Power/QuickShutdownView.swift：总览的关机 / 重启 / 取消和倒计时，原地下展的应用勾选、搜索、退出选项及提交反馈，菜单栏保留倒计时。
- Authorization/UnattendedAuthView.swift：菜单栏无人值守授权的原地展开区，包含本机钥匙串密码录入 / 更换 / 删除、可展开自动批准选项（隐私与安全 / 软件权限许可 / 密码与通行密钥 / 已弹出的请求）、截止选项、自动续用状态（正在恢复 / 等待恢复）与保持关闭、开启验证与取消、辅助功能授权引导、运行状态一键关闭与脱敏活动记录。
- Fan/FanView.swift：摘要显示档位下拉菜单，多风扇从摘要按目标选档，展开区展示各台状态和参数，转速与温度独立排版；有逐台控制、固定转速滑杆或授权等内容时可展开，兼容原有档位和旧自定义曲线；悬停区分热点与参考温度，临时保护与确认失败明确显示。
- Time/TimeComparisonView.swift：收起时显示两地时间，原地展开双时钟、日期编辑与当天滑杆；完成保留换算，现在 / 关闭面板复位，仅可见时定时更新。

- Updates/UpdateModel.swift：固定签名 feed 的定时 / 手动检查、独立 Sparkle 会话、来源校验和安全重试；不调用 GitHub API，不改配置或助手注册。
- Updates/UpdateUserDriver.swift：检查 / 下载停滞 / 准备的截止时间、取消与迟到回调隔离；重试前立即确认框架错误，复用同一窗口，框架负责双重验签和安装。
- Updates/UpdateFailure.swift：更新阶段 / 截止时间配置和嵌套网络、HTTP、签名、配置及安装错误的中文分类。
- Updates/UpdatePanel.swift：紧凑原生更新窗口、进度及一次性操作 / 关闭语义。

- `Panel/CategoryScrollReceiver.swift` 识别总览面板内的横向滚轮与触控板手势，过滤惯性及纵向滚动。
- `InformationFeeds/PanelFeed.swift` 保存单项最近读数并按可见性、数据源刷新周期与失败状态安排下次读取。
- `InformationFeeds/WeatherMarketsView.swift` 展示天气、选城与三项行情，保留行情更新失败的收起态提示。
- `InformationFeeds/GitHubContributionsView.swift` 收起时展示一行贡献总数，向下展开热力图，保留悬停读数和原位重试。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
