# 本机命令行

先打开 Vorsmate，再用同一个 `.app` 包内的可执行文件运行命令。以下以仓库根目录下的开发版为例。

```sh
vorsmate="$PWD/artifacts/dev/run/Vorsmate.app/Contents/MacOS/Vorsmate"
"$vorsmate" --help
"$vorsmate" actions
"$vorsmate" modules
"$vorsmate" status
"$vorsmate" shortcut window-drag set option
```

| 命令 | 用途 |
| --- | --- |
| `modules` / `module <ID> <on\|off>` | 查看可用及已启用模块，或启停指定模块 |
| `status` | 查看快捷键、设备管理模式、风扇控制及常用动作状态 |
| `shortcut screenshot get` / `clear` / `set option+shift 0 A` | 查询、清除或设置截图组合键。修饰键用 `command`、`option`、`shift`、`control`，以 `+` 连接。数字是 macOS 虚拟键码 |
| `shortcut window-drag get` / `set option` | 查询或更换窗口拖动触发键。使用无效选项时会返回可选值 |
| `devices <通道>` | 返回设备 ID、名称、是否可用及是否为当前设备。通道可选 `inputSource`、`audioInput`、`audioOutput` |
| `action device <通道> <off\|auto\|locked>` | 关闭管理、恢复自动或锁定当前设备 |
| `action select-device <通道> <设备 ID>` | 选择并锁定指定设备 |
| `action screenshot` / `action cover` / `action cleanup` | 截图、收藏 Apple Music 封面或执行 Mole 默认清理 |
| `action keep-awake <on\|off>` | 打开或关闭防锁屏 |
| `action open-list <open\|close>` | 挂载网盘或停止挂载 |
| `action fan <风扇 ID> <auto\|balanced\|enhanced>` | 从 `status` 查到风扇 ID 后切换自动、均衡、增强档位。需要已授权且当前可用的风扇助手 |

`--help` 和 `actions` 输出纯文本，其余命令返回 JSON。退出状态 0 表示命令已处理，`accepted` 表示异步动作已提交，可再次查询 `status` 或 `devices` 确认结果。失败返回非零退出状态，原因位于 JSON 的 `error` 或标准错误输出。同一登录用户下的脚本可以调用，动作沿用面板的模块开关、设备校验和系统权限。原有 `--inspect` 可直接读取设备和风扇，无需打开 Vorsmate。

使用独立构建包的 `--preview` 可测试同一套命令。命令需通过该测试包的可执行文件调用，操作只影响测试模式中的模拟设备和内存偏好。

## 小米遥控器可选动作

RC003 的动作菜单已有启动应用、音量加减、静音、播放暂停和上一首／下一首。下表列出可以接进同一个菜单的 Vorsmate 动作。遥控器接宿主动作时可以直接复用面板控制器。

| 动作 | 现有入口和接入条件 |
| --- | --- |
| 截图、清理、防锁屏 | CLI 和面板均已有入口；防锁屏可做成一个切换选项 |
| 输入法、麦克风、播放设备 | CLI 和面板均可按设备 ID 选择并锁定，也可回到自动模式；目标离线时沿用现有回退规则 |
| 风扇自动、均衡、增强 | CLI 和面板均已有入口；沿用助手授权与硬件保护 |
| 网盘打开／关闭、收藏音乐封面 | CLI 和面板均已有入口；分别依赖本机网盘连接器和 Eagle |
| 关机、重启、取消 | 面板已有入口；遥控器应进入五秒倒计时并提供取消，避免长按连发 |
| 收藏当前网页 | 需从前台浏览器取得当前标签页地址，并指定收藏位置 |
