# 本机命令行

用 `volair widget check <FILE.json>` 离线[校验自定义信息](widgets/README.md)。无需启动菜单栏实例，不写入绑定或输出文件内容。

图床通过本机签名程序执行。运行 `volair image-host capabilities` 只检查协议与动作。首次配置可从「工具 → 图床」进入，也可在终端中交互运行 `volair image-host configure`。密钥不要放在命令参数或日志。自动公开必须核对当前域名，使用面板选择或本机 `image-host paste-mode auto <当前域名>`。恢复确认和仅本地模式分别使用 confirm 和 local。旧版 Eagle 记录仅可在已确认的同一图库下用 adopt-eagle 从标准输入接续。静态 SVG 可通过标准输入的 `validate-svg` 动作离线校验，无需读取凭据。详见 [Air 图片管理](../air/images.md)。

其他本机控制命令先打开 Volair，再用同一个应用包内的 `volair` 执行命令。新装的入口是 `/Applications/Volair.app/Contents/MacOS/volair`。从旧版更新时，沿用原应用位置，包内原有的 `Vorsmate` 可执行文件继续接受同样的命令。

以仓库根目录的开发版为例。

```sh
volair="$PWD/artifacts/dev/run/Volair.app/Contents/MacOS/volair"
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
| `remote presets` / `remote show` / `remote set` | 查看遥控器预设、读取生效键位或一次保存多项修改 |
| `devices <通道>` | 返回设备 ID、名称、是否可用及是否为当前设备。通道可选 `inputSource`、`audioInput`、`audioOutput` |
| `action device <通道> <off\|auto\|locked>` | 关闭管理、恢复自动或锁定当前设备 |
| `action select-device <通道> <设备 ID>` | 选择并锁定指定设备 |
| `action screenshot` / `action cover` / `action cleanup` | 截图、收藏 Apple Music 封面或执行 Mole 默认清理 |
| `action keep-awake <on\|off>` | 打开或关闭防锁屏并保存开关 |
| `action open-list <open\|close>` | 挂载网盘或停止挂载 |
| `action fan <风扇 ID> <auto\|balanced\|enhanced>` | 从 `status` 查到风扇 ID 后切换自动、均衡、增强档位。需要已授权且当前可用的风扇助手 |

`--help`、`actions` 和 `remote --help` 输出纯文本，其余命令返回 JSON。退出状态 0 表示命令已处理，`accepted` 表示异步动作已提交，可再次查询 `status` 或 `devices` 确认结果。失败返回非零退出状态，原因位于 JSON 的 `error` 或标准错误输出。同一登录用户下的脚本可以调用，动作沿用面板的模块开关、设备校验和系统权限。原有 `--inspect` 可直接读取设备和风扇，无需先打开 Volair。

使用独立构建包的 `--preview` 可测试同一套命令。命令需通过该测试包的可执行文件调用，操作只影响测试模式中的模拟设备和内存偏好。

## 遥控器预设

```sh
volair remote presets
volair remote show default
volair remote show all home
volair remote show com.google.Chrome home
volair remote set com.google.Chrome home single=copy
volair remote set com.google.Chrome home single=inherit
volair remote set all home single=paste double=copy long=mission-control hold=once
```

`presets` 返回每个方案的名称和 ID。`show` 默认读取默认方案，可以指定应用 ID 或 `all`，并可在末尾指定一个实体键。结果中的 `buttons` 列出生效绑定，未列出的键沿用原生输入。应用专属设置列在 `overrides`。

`set` 可以一次修改同一个键的多个字段。`default` 写默认方案，应用 ID 只写该方案，`inherit` 清除应用对其中一项的覆盖。`all` 写默认方案并清除各应用对本次指定字段的覆盖，其他字段保留。用 `hold=once` 关闭连发，或用 `hold=repeatSingle`、`hold=repeatLong` 设置连发。默认方案没有配置该键时，用 `all` 单独设置连发只写入已有动作的应用方案，默认方案继续透传实体键。

多个字段会一起校验和保存。成功返回 `saved`，相同配置返回 `unchanged`，运行中的遥控器插件会重新读取已保存的键位。

```sh
volair remote --help
volair remote set default menu single=screenshot-clipboard double=screenshot-translate long=screenshot
volair remote set default back single=shortcut:command+shift:0:A
volair remote set default menu 'long={"kind":"vorsmate","hostAction":{"screenshot":{}}}'
```

动作支持常用名称、`shortcut:修饰键:键码[:标签]` 和 `show` 返回的动作 JSON。带空格的标签或动作 JSON 要作为一个 Shell 参数传入。键位配置会沿用面板的权限检查和手势判定，完整说明见[小米遥控器配置](remote.md)。
