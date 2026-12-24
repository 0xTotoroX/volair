# VorsmateUITests/

> L2 | 父级: ../../AGENTS.md

- Devices/SourceListTests.swift：AppKit 合成事件验证三点即时起拖、点击与排序分离、松手一次提交、取消、保存回滚、边缘停留自动滚动及回读 / 外部配置变化、界面重绘前的过时提交、动画移除命中保护及保留窗口关闭；不连接真实硬件。真实鼠标手感仍需原生界面验收。

- Updates/UpdatePanelTests.swift：安装 / 稍后 / 关闭只消费一次回调，新状态保留及不可中断阶段的关闭保护。
- Updates/UpdateSessionTests.swift：可推进等待器覆盖检查前卡住、下载停滞 / 续期、立即确认框架错误、安全重试、旧回调隔离、后台安静失败与安装阶段保护，不请求网络或真实安装。

- MissionControl/MissionControlClickTests.swift：缩略图重排、按下松开配对、普通点击透传与重复点击拦截。
- Panel/PluginHostTests.swift：Agent 额度刷新失败保留原时间、恢复后清除错误、隐藏后清除缓存和拒绝迟到结果、覆盖边界/成对/分类及固定种子多模块启停组合与批量差量切换、可见时逐项切换及隐藏时停止转发界面变化、时间对照调序及待办一级分类预览、保存失败不改运行态、禁用跨实例恢复。
- Panel/AgentQuotaOwnershipTests.swift：双账号切换、外部登录变化、同帧快速关开、未知身份、同号失败、并行身份复核、迟到回复，以及双列读数缺项和真实零值。
- Panel/WidgetSectionTests.swift：自定义信息跨日、出错后恢复、多源本机配置、跨来源悬停与复位、窄面板与深浅外观。
- Panel/TimeAlignmentTests.swift：时刻带整点、23/25 小时日、非整点时差和游标两端。
- Panel/MenuBarPinsTests.swift：临时偏好域、新旧显示策略、原生按钮的屏幕坐标定位、负坐标和标题宽度变化、关闭状态点开固定模块、单个按钮悬停和离开、启停恢复和固定页连续切换定高。
- Panel/PanelRemoteTests.swift：面板临时映射、会话消息、按住确认、设置页导航、长列表滚动和关闭面板。
- Panel/QuotaResetTests.swift：精确重置时刻、相对时长、旧记录、刷新间隔与到期停止。
- Panel/QuotaReadoutTests.swift：同色异时、跨日与跨年、失败后重试、历史状态的朗读、首次无数据与减少动态效果下的行高。
- Panel/CategoryGullTests.swift：检查跨分类飞行的起落位置和反向接续，以及 GitHub 触手的变化范围、单次播放、移出复位和重播。
- Panel/PanelDesignTests.swift：插件图标在三种尺寸下的镂空、旋转边界、逐帧差异、快速跨行、停止归位与尺寸、余量色标连续性与低余量数字配色、风扇速度与角度连续性、温标有效范围、雨雪动效与静态图层、最小报价样本数。
- Panel/PanelViewportTests.swift：核对天气占位与读数的行高、长活动记录的滚动区域、不同详情切换时只提交目标高度，以及旧尺寸晚到后窗口只纠正一次。
- Panel/StatusFeedbackTests.swift：菜单栏优先级、面板打开与查看状态的定位、并行状态提示、先回读再确认及停用后丢弃迟到结果。
- Panel/AntigravityModelTests.swift 用虚构账号验证仅主动展开账号列表刷新、收起取消与手动刷新隔离、登录入列、重复登录与取消、切换完成后回读一致才移动当前勾、冷却倒计时与到期恢复、单项额度归入对应内圈或外圈、测试模式隔离、旧邮箱清单兼容、名单写入失败与移除回退、重载作废旧请求，以及按邮箱保留与清理额度记录。
- Remote/TypelessRecoveryTests.swift：用内存替身验证检查写日志但不重开、键盘和遥控器故障摘要、恢复确认与取消以及退出超时。
- Remote/RemoteHostActionTests.swift：用预览模型验证宿主动作与遥控器不得触发仅退出软件，用 AppKit 通知验证多级菜单、快速重开和提交期间的弹层保护。
- Remote/RemoteCLITests.swift：验证预设清单、应用继承、单预设写入、全预设一次保存及无效参数回滚。
- Fan/FanModelTests.swift：Mock 风扇驱动验证四项并列选择的旧配置兼容、均衡 / 增强直接切换、固定 / 曲线保存和启动 / 唤醒恢复、空闲停轮询、未授权 / 争抢与停用在途命令隔离、后台读数安静刷新 / 去重、读取中切档和停用重启恢复。
- Screenshot/TranslationModelTests.swift：Mock 驱动验证截图插件启停、快捷键保留面板与按钮先收起、跨屏吸附及失败释放、框选、矢量标注增删与 Esc / 调整选区重置、纯 OCR 与错误保留、按需翻译对照与 DeepSeek 预设、贴图钉住与先关叠层再保存流程及录屏权限流。
- Tasks/TaskInteractionTests.swift 验证跨列表移动、撤销、联动完成、拖动会话、快捷键、树枝像素对齐和悬停、折叠时的原生布局。
- Tasks/TasksModelTests.swift 使用内存客户端验证插件启停、相同待办回读不触发刷新、离线恢复、新增保存回执、并发改名冲突、勾选和只读清单。 包括 386 点布局、旧版服务不触发增强读取、图片未加载和原生写失败后的正常完成。
- OpenList/OpenListModelTests.swift：后台操作、重复提交、停止保护及状态回读。
- MoleCleanup/MoleCleanupModelTests.swift：首次点按直接提交默认清理，连续点按只执行一次。

- `Panel/CategoryScrollTests.swift` 验证滚轮、触控板、惯性与纵向意图区分。`InformationFeeds/PanelFeedTests.swift` 验证取消、迟到结果、重复读数与错误去重、行情样本上限与清空、失败保留读数及恢复。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
