# 工具模块

从「更多 → 功能模块…」开启「收藏封面」或「网盘」。开启后可在「工具」页展开操作。

## 收藏封面

打开 Eagle 并载入目标素材库，在「音乐」中播放或选中歌曲，然后点「收藏当前封面」。首次需要允许 Vorsmate 自动化控制「音乐」。封面按原始字节导入到 Eagle 的「音乐封面」，并补充歌曲、歌手和专辑信息。同名或同歌手同专辑的封面会跳过。

## 网盘

现有 OpenList 按需挂载用户可将本机连接器的 `runner.py` 和 `mounts.py` 放在 `~/Library/Application Support/OpenList-OnDemand/Connector/`，并保留已配置的 `/usr/bin/python3`、rclone、挂载用 LaunchAgent 模板与本机连接。模块提供「打开配置目录」入口。连接器、账号信息和挂载配置由使用者在本机管理。

「开启网盘」挂载各卷并打开 Finder。「打开 OpenList」按需接通专用连接，在默认浏览器打开部署的 OpenList 首页，单独使用它无需挂载或运行 rclone 管理页。「rclone 管理」打开本机 rclone 的网页登录入口。「关闭网盘」继续使用连接器原有的挂载、rclone 网页任务、服务与待上传检查，随后关闭专用连接。

本机连接器保留 `status`、`start`、`stop` 和 `gui` 四个命令。「打开 OpenList」需要额外支持 `site` 命令。该命令应在原有操作锁内接通隧道并确认 OpenList 已响应，成功时仅输出本机首页地址（`http://127.0.0.1:<端口>/`），连接失败时以非零状态退出。旧连接器可继续用于挂载与 rclone 管理。
