# VorsmateUITests/

> L2 | 父级: ../../AGENTS.md

- Devices/SourceListTests.swift：AppKit 合成事件验证三点即时起拖、点击与排序分离、松手一次提交、取消、保存回滚、边缘停留自动滚动及回读 / 外部配置变化、界面重绘前的过时提交、动画移除命中保护及保留窗口关闭；不连接真实硬件。真实鼠标手感仍需原生界面验收。

- Updates/UpdatePanelTests.swift：安装 / 稍后 / 关闭只消费一次回调，新状态保留及不可中断阶段的关闭保护。
- Updates/UpdateSessionTests.swift：可推进等待器覆盖检查前卡住、下载停滞 / 续期、立即确认框架错误、安全重试、旧回调隔离、后台安静失败与安装阶段保护，不请求网络或真实安装。

- MissionControl/MissionControlClickTests.swift：缩略图重排、按下松开配对、普通点击透传与重复点击拦截。
- Panel/PluginHostTests.swift：分批遍历全部启停组合、可见时逐项切换及隐藏时停止转发界面变化、时间对照调序及待办一级分类预览、保存失败不改运行态、禁用跨实例恢复。
- Panel/PanelViewportTests.swift：以长活动记录核对原生窗口尺寸变化后的滚动区域。
- Panel/StatusFeedbackTests.swift：菜单栏优先级、面板打开与查看状态的定位、并行状态提示、先回读再确认及停用后丢弃迟到结果。
- Panel/AntigravityModelTests.swift 用虚构账号验证登录入列、重复登录与取消、切换完成后回读一致才移动当前勾、冷却倒计时与到期恢复、单项额度归入对应内圈或外圈、测试模式隔离、旧邮箱清单兼容、名单写入失败与移除回退、重载作废旧请求，以及按邮箱保留与清理额度记录。
- Remote/TypelessRecoveryTests.swift：用内存替身验证检查写日志但不重开、键盘和遥控器故障摘要、恢复确认与取消以及退出超时。
- Remote/RemoteHostActionTests.swift：用预览模型验证宿主动作，用 AppKit 通知验证多级菜单、快速重开和提交期间的弹层保护。
- Remote/RemoteCLITests.swift：验证预设清单、应用继承、单预设写入、全预设一次保存及无效参数回滚。
- Fan/FanModelTests.swift：Mock 风扇驱动验证四项并列选择的旧配置兼容、均衡 / 增强直接切换、固定 / 曲线保存和启动 / 唤醒恢复、空闲停轮询、未授权 / 争抢与停用在途命令隔离、后台读数安静刷新 / 去重、读取中切档和停用重启恢复。
- Screenshot/TranslationModelTests.swift：Mock 驱动验证截图插件启停、单入口框选、矢量标注增删与 Esc / 调整选区重置、纯 OCR 与错误保留、按需翻译对照与 DeepSeek 预设、贴图钉住与先关叠层再保存流程及录屏权限流。
- Tasks/TasksModelTests.swift 使用内存客户端验证插件启停、相同待办回读不触发刷新、离线恢复、新增保存回执、并发改名冲突、勾选和只读清单。
- OpenList/OpenListModelTests.swift：后台操作、重复提交、停止保护及状态回读。
- MoleCleanup/MoleCleanupModelTests.swift：首次点按直接提交默认清理，连续点按只执行一次。

- `Panel/CategoryScrollTests.swift` 验证滚轮、触控板、惯性与纵向意图区分。`InformationFeeds/PanelFeedTests.swift` 验证取消、迟到结果与失败后保留读数。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
