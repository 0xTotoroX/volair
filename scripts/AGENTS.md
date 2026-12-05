# scripts/

> L2 | 父级: ../AGENTS.md

- import-remote.py：只读导入当前 RC003 的用户配置，已编辑的目标档案不会被覆盖。
- build.sh 同时输出独立签名的 VorsmateRemote.app，主包记录临时签名时的配套插件哈希。
- 构建时通过 VORSMATE_REMINDERS_CONNECTOR_ARCHIVE 附带 Mac 提醒事项连接器。日常开发版也识别 artifacts/optional/RemindersConnector.zip。正式发行要求两种运行时和签名的分区助手齐全。
- build.sh 将 README 和公开使用文档明确列入包内 Help 目录，供应用备份至 iCloud Drive。
- build.sh：常规 release 构建，--universal 包含 arm64 / x86_64，--development 使用 debug 并标记开发包；逐层签署 Sparkle、主应用、助手及配套插件，核对签名后替换构建产物，不安装或发布。
- dev.sh：先构建和验签，再重开同路径实例；本机选用助手跟随时，核对包内助手与实际应答进程、按需重新登记。打开失败恢复上一份包，--build-only 仅构建验收包，--reload-at 可从隔离工作树重载同一仓库已有的日常开发版。
- package.sh：验证应用及助手的两种架构、签名和许可，将 Volair.app、Applications 链接及安装说明打包为 Volair-<版本>.dmg。
- prepare-release.sh：从已验收的版本标签独立构建，签名并核验发行应用、DMG 与更新清单，保存到 artifacts/releases/<标签>/。
- make-icon.swift：从 Resources/AppIcon-Source.png 导出 AppIcon.png、iconset 与 AppIcon.icns，并生成同轮廓单色矢量 StatusIcon.pdf。

- appcast.sh：给 DMG 和 volair.xml 分别签名。1.0.0 同时生成同字节旧命名 DMG 和兼容 appcast.xml。
- verify-update.swift：只使用应用公钥核验 feed / 安装包签名、长度与版本 / 构建号，不访问钥匙串或写入文件。
- publish-appcast.sh：验证公开附件和两重签名，把 volair.xml 推到 updates 分支。1.0.0 的兼容 appcast.xml 同次发布，供旧版升级后衔接。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
