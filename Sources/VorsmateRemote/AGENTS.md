# VorsmateRemote

RemoteVoiceLink 通过当前 RC003 的标准蓝牙电池服务回读百分比，电量进入编辑面板状态，断开时清除。

RemoteMonitor 检查 macOS 安全输入，受限时中止待处理手势，按当前方案交还原生音量键并更新面板。限制解除后自动恢复手势映射和就绪提示。

独立可选的 RC003 插件。HostIdentity 校验配套父进程，App 负责控制管道和退出。App 向宿主回传当前配置和保存结果，RemoteMonitor 负责持久化。RemoteWindow 保留独立预览和显式真机验收入口；模型点选与录入复用 VorsmateRemoteUI。RemoteMonitor 只读取匹配的键盘报告，随前台应用切换键位、取消未完成手势并调度连发。ReturnLease 回验、恢复设备映射；ActionOutput 发送快捷键、媒体动作并打开应用。RemoteVoiceLink 协商 ATVV 并处理语音键的会话。RemoteAudioOutput 将 16 kHz PCM 写到指定 UID 的音频队列，末尾排空，断开立即停止。Typeless 使用与普通组合键相同的左右修饰键事件。

手势按 HID 报告时间判定，等待组合键的间隔不阻塞主线程。语音会话按首包和连续包的到达时间检测中断。系统音频缓冲用满时按序暂存至多八秒采样，覆盖连接后成批送达的语音数据。缓冲归还后合并写入。音频尾包排空后确认队列已停止，再接续新会话。

手势和配置存储在 VorsmateCore；面板与 CLI 写入共用独立档案，CLI 保存后宿主通过观察命令触发重新读盘。本机个人键位仅通过显式导入迁移。预览不读取个人配置、不访问设备、不写文件。

Vorsmate 功能由 ActionOutput 经继承管道交给通过身份校验的宿主执行。宿主动作可绑定单击、双击或长按，同一次按住不连发。
