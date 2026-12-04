# 本机命令行

先打开 Volair，再用同一个应用包内的 `volair` 执行命令。新装的入口是 `/Applications/Volair.app/Contents/MacOS/volair`。从旧版更新时，沿用原应用位置，包内原有的 `Vorsmate` 可执行文件继续接受同样的命令。

以仓库根目录的开发版为例。

```sh
volair="$PWD/artifacts/dev/run/Vorsmate.app/Contents/MacOS/volair"
"$volair" --help
"$volair" actions
"$volair" modules
"$volair" status
"$volair" shortcut window-drag set option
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

`--help` 和 `actions` 输出纯文本，其余命令返回 JSON。退出状态 0 表示命令已处理，`accepted` 表示异步动作已提交，可再次查询 `status` 或 `devices` 确认结果。失败返回非零退出状态，原因位于 JSON 的 `error` 或标准错误输出。同一登录用户下的脚本可以调用，动作沿用面板的模块开关、设备校验和系统权限。原有 `--inspect` 可直接读取设备和风扇，无需先打开 Volair。

使用独立构建包的 `--preview` 可测试同一套命令。命令需通过该测试包的可执行文件调用，操作只影响测试模式中的模拟设备和内存偏好。

实体按键可在动作菜单中直接绑定 Volair 功能，完整列表与权限说明见[小米遥控器配置](remote.md)。
