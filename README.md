<div align="center">
  <img src="Resources/AppIcon.png" alt="Volair" width="96" />
  <h1>Volair</h1>
  <p>原生 Mac 菜单栏面板，集中管理输入法、音频设备、风扇、时间对照与常用系统工具。</p>
  <p>
    <strong>简体中文</strong> ·
    <a href="README.en.md">English</a> ·
    <a href="https://volair.0xtotoro.com/?lang=zh">官网</a> ·
    <a href="https://github.com/0xTotoroX/volair/releases/latest">下载</a> ·
    <a href="https://github.com/0xTotoroX/volair/issues">问题反馈</a>
  </p>
  <p>
    <a href="https://github.com/0xTotoroX/volair/actions/workflows/ci.yml"><img src="https://github.com/0xTotoroX/volair/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License" /></a>
  </p>
</div>

## 功能

面板按信息、待办、工具、系统组织内容。点击分类、横滚鼠标滚轮或用触控板双指左右滑动即可切换。点右上角「更多 → 功能模块…」，可开关模块、调整顺序，或点开关左侧的图钉，把模块固定在菜单栏主图标右侧。点击固定图标直达该模块。启用待办后，点该分类直接查看清单。应用基于 SwiftUI 与 AppKit 构建，macOS 26 及以上支持系统 Liquid Glass。天气和行情开启后从各自的数据源读数，无需注册账号。

### 内置模块

| 分类 | 模块 | 说明 |
| --- | --- | --- |
| 系统 | 输入法 | 快速切换或锁定系统输入源，拖动排序后按优先级自动选择。 |
| 系统 | 音频设备 | 分别管理麦克风与播放设备的优先级和锁定，断连回退、重连恢复；支持的无线麦在发射器连接后才参与选择。 |
| 系统 | 风扇控制 | 自动、均衡、增强、自定义四档切换，支持温度平滑缓降、固定转速与睡眠唤醒自动恢复。 |
| 信息 | 时间对照 | 一行显示当地与对比时区时间，展开后拖动两条时刻带共用的游标，或直接编辑日期和时间。自动处理夏令时。 |
| 系统 | 一键关机 | 点「电源」可关机、重启或仅退出软件。三项共用 10 秒可取消倒计时、应用勾选和强制退出选项。「仅退出软件」保留未选应用，不改变下次开机的窗口恢复设置。 |
| 系统 | 无人值守授权 | 在「功能模块」中可将菜单栏状态设为「仅异常时显示」。可按请求类型设置确认方式。重开应用会保留截止方式；上次开着退出且未到原截止时间时，校验本机凭据与权限后自动续用，验证期间可随时保持关闭。 |
| 系统 | 防锁屏 | 开启后让空闲屏幕保持唤醒。开关会保存，重开 Volair 时自动恢复。手动锁屏照常可用。 |

### 可选模块

默认关闭，可在右上角「功能模块…」开启。

| 模块 | 说明 |
| --- | --- |
| 天气 | 选择城市后查看当前气温与天气状况，点开可看当天温度范围和数据时间。数据来自 Open-Meteo。 |
| 行情 | 点开查看纳斯达克 100、比特币美元价格和美元兑人民币参考汇率，每项标注来源及报价时间。再点收起。 |
| GitHub 贡献 | 在信息页查看近一年的贡献次数和热力图。通过本机 GitHub CLI 当前登录的账号读取，登录后在「功能模块…」开启。 |
| 自定义信息 | 用「添加文件…」绑定本机 JSON。每个来源各占一行，展开看明细、进度和七日记录。支持[开发接入与离线校验](docs/widgets/README.md)。 |
| Agent 额度 | 展开时读取所选来源的剩余额度。能确定重置时间时，按周期显示倒计时。Antigravity 按账号核对，两组模型按周期并排比较。未能确认账号时不显示历史结果。 |
| Antigravity | 点「添加」为每个账号完成一次官方 `agy` 登录。之后点邮箱可切换桌面端和新开的 `agy`，并查看 Gemini 与 Claude / GPT 的 5 小时和每周额度。桌面邮箱核对需要辅助功能权限。 |
| 待办 | 查看 Apple 提醒事项的所有群组、未分组列表和分区。单击名称编辑，双击进入或查看详情，点圆圈完成。拖到父项或清单归类，Tab 缩进，Shift+Tab 提升。右键可复制、剪切、粘贴、撤销或粘贴图片。首次使用从待办页「打开连接器」授权，原生子任务、排序和图片需要连接器 1.4.0 或更高版本。 |
| 图床 | 在工具页上传剪贴板或文件中的图片，查看待处理任务。可连接 Cloudflare R2 并将原图归档到 Eagle。公开链接可被任何持有网址的人访问，启用前请核对[目标和粘贴策略](air/images.md)。 |
| 截图与翻译 | 快捷键触发全屏窗口吸附框选，支持矩形、箭头与画笔标注，离线 OCR 复制、系统离线翻译或自定义 OpenAI 兼容接口原场景回填，以及可缩放调透明度的桌面贴图。 |
| 窗口拖动 | 授予 Volair 辅助功能权限后，按住 ⌥ Option，用左键拖动可移动窗口。可在「更多 → 快捷键…」更换触发键。 |
| 调度中心关闭窗口 | 进入调度中心，将指针移到窗口缩略图，点击左上角的 × 关闭该窗口。需要辅助功能权限，未保存文稿由应用提示。 |
| 清理系统垃圾 | 点按后使用已安装的 Mole CLI 执行默认清理，收起面板后仍会继续，完成时显示释放空间。 |
| 小米遥控器 | 将构建出的 `VorsmateRemote.app` 放在 `Vorsmate.app` 同目录后启用，为 RC003 按键配置分应用快捷键、手势与按住连发，支持通过 MiRemoteV 2ch 虚拟音频设备收音。面板打开时可用方向键和确定键[操作设置](docs/remote.md#面板导航)，收起后恢复原方案。 |
| 收藏封面 | 把 Apple Music 正在播放或选中歌曲的原始封面收藏到 Eagle 的「音乐封面」，自动补充歌曲信息并去重。需要打开 Eagle，并允许 Volair 访问「音乐」。 |
| 网盘 | 从工具页挂载或关闭网盘，也可直接打开 OpenList 首页和 rclone 管理页。需要先配置[本机连接器](docs/tool-integrations.md)。 |

## iCloud 备份与同步

在「更多 → iCloud 备份与同步…」启用后，可通过 iCloud Drive 同步应用偏好和遥控器键位，并恢复历史版本。详见 [iCloud 备份与同步](docs/icloud.md)。

## 安装

### 系统要求

macOS 14 及以上，支持 Apple Silicon 与 Intel（Universal 通用安装包）；应用界面目前为简体中文。

### 下载安装包

1. 从 [最新版发布页](https://github.com/0xTotoroX/volair/releases/latest) 下载 `Volair-<版本号>.dmg`。
2. 打开磁盘镜像，将 `Volair.app` 拖入 `Applications`。
3. 从“应用程序”启动，点击菜单栏图标打开面板。

### 更新与升级

应用会在启动一分钟后及每 12 小时自动检查固定签名源，也可在右上角菜单手动检查；更新清单与安装包均经过双重签名验证，升级保留配置与风扇助手授权。

Volair 是 Vorsmate 的新名称。从已安装的 Vorsmate v0.8.0 检查更新，沿原入口升级至 Volair 1.0.0。首次升级保留现有应用位置和历史配置。

从 `v0.3.2` 及更早版本升级时，因安装包命名规则变更，需从 Releases 手动安装一次 `v0.4.0` 或更新版本，之后恢复应用内自动更新。

### 从源码构建

需要 Xcode 26+ 与 Swift 6 / macOS SDK。

```sh
git clone https://github.com/0xTotoroX/volair.git
cd volair
swift test
bash scripts/dev.sh
```

默认临时签名构建支持输入法、音频和风扇监控。通用 DMG 须包含独立 **Reminders Connector** 提供的固定签名包。构建默认查找同级的 `../reminders-connector/dist/RemindersConnector.zip`，隔离 worktree 可通过 `REMINDERS_CONNECTOR_ARCHIVE` 指定。缺少默认归档时可继续构建开发版，Universal 构建会下载固定的 GitHub Release 附件。

```sh
VORSMATE_SIGN_IDENTITY='证书名称或指纹' bash scripts/build.sh --universal
bash scripts/package.sh
```

正式构建产物位于 `dist/`，完整本地开发与签名说明见 [CONTRIBUTING.md](CONTRIBUTING.md#本地开发)。

## 使用要点

- 设备切换与排序：输入法与音频均提供关闭、自动、锁定三种模式；展开列表后点击即切换并锁定，直接拖动整行调整优先级，松手保存，拖出列表或按 `Esc` 取消。音频应用若自带设备选项，请设为“系统默认”。
- 面板与后台管理：鼠标离开面板后自动收起，后台规则继续生效；登录时启动、功能模块管理、检查更新、关于和退出均位于右上角菜单。
- 权限与隐私：风扇调速需在面板内授权独立助手；无人值守授权需辅助功能权限，管理员密码仅保存在本机非同步钥匙串，不录音、不记录键盘输入。

## 文档

- [无线麦支持说明](docs/wireless-microphones.md)
- [风扇控制规则](docs/fan-control.md)
- [无人值守授权说明](docs/unattended-auth.md)
- [小米遥控器配置](docs/remote.md)
- [本机命令行](docs/cli.md)
- [更新机制与发布](docs/updates.md)
- [Volair 设计总纲](DESIGN.md) · [Air 设计系统](air/DESIGN.md)
- [Air 浏览器扩展与 Obsidian 插件](air/README.md)
- [共享提醒事项连接器与 `rem` 命令](docs/updates.md#提醒事项连接器)

## 参与贡献与许可

欢迎提交 Issue 与 Pull Request，开发流程见[贡献指南](CONTRIBUTING.md)，安全问题请通过[安全政策](SECURITY.md)报告。

基于 [MIT License](LICENSE) 开源，随应用分发的第三方源码与许可见[第三方通知](THIRD_PARTY_NOTICES.md)。
