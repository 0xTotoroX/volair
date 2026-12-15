# 应用更新

更新器在启动一分钟后、之后每 12 小时检查一次，菜单也可手动检查。

- Volair 1.0.0 及以后使用 `https://raw.githubusercontent.com/0xTotoroX/volair/updates/volair.xml`。
- Vorsmate v0.8.0 内置 `https://raw.githubusercontent.com/0xTotoroX/vorsmate/updates/appcast.xml`。该清单保留至 1.0.0 的升级入口，因为旧更新器只接受原仓库路径和原安装包名。

不再先请求 GitHub Releases API，也不使用只适用于正式版的 `/latest`。Sparkle 根据实际构建号选择更新并阻止降级。更新描述必须通过 Ed25519 签名验证，安装包也必须在解包前通过独立签名验证；只接受对应版本的官方 Universal DMG。不会因获取失败改用未签名或外部来源。

## 等待、取消与重试

检查从开始即有 20 秒截止，覆盖框架回调前的助手探测和更新源读取。下载 60 秒没有收到新数据时结束等待，有实际进展会续期；准备阶段最多等待 120 秒。进入实际安装后不强制中断。

手动失败在同一紧凑窗口明确区分断网、无法连接服务器、HTTP 状态、更新描述错误、来源不符、验签失败、配置与安装问题，提供“重试 / 关闭”。取消或超时使旧会话失效，迟到的检查、关闭或安装确认不能覆盖新操作。重试前会立即确认框架错误，避免留着未结束的旧会话。后台无更新和失败保持安静；发现新版后仍由用户确认下载和重启。

## 配置与助手

设置保存在应用包外的 Application Support。更新不改写或删除配置，不注销或重建风扇服务。应用正常退出先归还风扇控制，启动后在模块启用、助手已授权且无竞争工具时恢复保存的方案；首次未设置时由系统自动控制。

应用标识、助手标识、LaunchDaemon 描述与签名团队必须保持兼容。改变团队或协议需要独立迁移与实机验收，不能承诺无条件继承授权。不可写的安装目录可能需要系统安装授权，与重新开启风扇助手不同。

## 发布更新

Sparkle 锁定于 `Package.resolved`。更新私钥保存在登录钥匙串，账户为 `app.vorsmate.mac`；包内 `SUPublicEDKey` 仅为公钥。私钥不入仓库或资产。独立 Fork 需创建自己的密钥，并更换仓库与固定 feed 地址。

确认待发布功能后，更新版本号并递增构建号，将变更提交并验收。给这次提交打上与应用版本相同的 `vX.Y.Z` 标签。此后可继续修改本地源码。发行脚本签出标签对应的独立工作树，按该提交的 `Package.resolved` 还原依赖，构建 Universal 应用、制作 DMG、签署更新清单，用包内公钥回验后一次性保存到 `artifacts/releases/<标签>/`。已有同名产物会保留。

```sh
# 将示例替换为已验收的版本标签
tag=vX.Y.Z
bash scripts/prepare-release.sh "$tag"
```

脚本读取本机仓库设置 `vorsmate.signIdentity`，也接受 `VORSMATE_SIGN_IDENTITY`。发行构建自动核对[连接器的最新稳定版](#提醒事项连接器)。候选目录保存本次通过验签的版本锁。日常使用的应用、当前分支及未提交的工作可继续使用。

### 发布文案与审核

标题使用 `Volair v<版本>`。先写完整英文，再写完整中文。两种语言的功能范围、依赖和限制保持一致。常规正式版标记为 Latest，保留历史版本的原记录。

1. **按产品能力组织。** 合并同类改动，优先呈现本次最重要的能力。例如将层级、排序和附件归入「待办」，将对应的连接器版本随功能说明。
2. **突出版本差异。** 对照上一个正式版，区分新增与改进。省略逐步操作、快捷键清单和实现细节，具体用法链接到对应版本的文档。
3. **说明用户能做什么。** 使用准确、克制的产品语言。保留影响使用决策的兼容要求、功能限制与隐私边界。开发过程、测试记录和内部术语留在验收资料中。

逐项核对 Volair、Air 的 Obsidian 插件与浏览器扩展、提醒事项连接器。有独立价值的 Air 更新单列一节，注明适用宿主。区分安装包内置、独立附件和仅提供源码的内容。没有实质变化的端可以略去。

首次公开或修改已发布文案前，向用户展示完整双语稿、目标版本及附件范围，待用户明确确认该稿。发布任务授权与文案确认分开记录。审核后如新增模块说明、改变功能范围或调整附件，重新提交受影响的内容。

### 发布附件与更新清单

常规 Release 上传 `Volair-<版本>.dmg`，镜像中的 `Volair.app` 自带提醒事项连接器。1.0.0 另附字节完全相同的 `Vorsmate-1.0.0.dmg`，用于旧版更新器，并提供两份 Air 独立 ZIP。签名更新清单单独发布至 updates 分支。以后只更新 `volair.xml`，让旧版仍能先升级至 1.0.0。版本、构建号、系统要求和签名都从最终产物取得。

审核发布说明并推送已确认的版本标签后，使用同一份产物创建 Release。下面的 `notes` 为已审核的双语说明文件。Release 公开后，再发布该包对应的更新清单。

```sh
release_dir="artifacts/releases/$tag"
dmg="$release_dir/Volair-${tag#v}.dmg"
attachments=("$dmg")
if [ "$tag" = v1.0.0 ]; then
    attachments+=("$release_dir/Vorsmate-1.0.0.dmg" "$air_browser_zip" "$air_obsidian_zip")
fi
python3 -B scripts/reminders-connector-release.py "$release_dir/reminders-connector.json" --check
gh release create "$tag" "${attachments[@]}" --verify-tag --title "Volair $tag" --notes-file "$notes" --latest
bash scripts/publish-appcast.sh "$release_dir/volair.xml" "$release_dir/Vorsmate.app" "$dmg"
```

脚本先用公钥检查清单和载荷，再核对公开 Release 附件的摘要。1.0.0 的两份清单验证成功后，写进 updates 分支的同一次提交。发布后从新旧固定地址匿名下载清单及对应安装包，再从原版验证发现和下载。

v0.3.0 / v0.3.1 使用匿名 API 发现更新。已发布的 v0.3.2 及更早版本限定旧安装包名，改名后它们的下一次升级需要手动安装包含命名兼容逻辑的新版本。当前源码接受对应官方版本的新文件名与旧 `-universal` 文件名，继续严格限制仓库、协议、路径与版本；不通过改名重新打包或覆盖旧版程序。应用标识和更新公钥继续保留。发布、完整升级与本机安装分别验收，见[验证范围](verification.md)。

## 提醒事项连接器

Reminders Connector 在同级独立仓库 `reminders-connector` 维护。连接器的构建、安装和 `rem` 命令以该仓库的说明为准。Volair 与 Palboo 使用同一份签名的 `RemindersConnector.zip`。

Universal 构建读取独立仓库 GitHub Latest 的稳定版，匿名查询失败时可用本机已登录的 GitHub CLI 查询同一接口。脚本核对发布附件的 SHA-256、版本、构建号、签名身份与双架构，在构建目录生成本次版本锁。包内签名资源和发行目录都保留这份锁，仓库版本锁用作开发默认值和发布下限。可用 `REMINDERS_CONNECTOR_ARCHIVE` 或旧变量 `VORSMATE_REMINDERS_CONNECTOR_ARCHIVE` 提供本地 ZIP。发行构建仅复用摘要匹配最新版的本地 ZIP。普通开发构建沿用仓库版本锁，缺少本地 ZIP 时仍可构建。

首次使用时在 Volair 启用「待办」模块，点击「打开连接器」，再在连接器窗口点击「连接」并授权。Volair 直接复用已连接的共享服务。待办页只在连接或读取失败时提供打开连接器和重试入口。Build 13 以前的共享服务仍可处理它支持的待办读写。实际安装与升级由同一签名的连接器负责，沿用原来的 macOS 授权身份、服务登记和配对记录。

连接器 1.4.0（build 18）提供可选的 Apple 原生附件、父子层级及排序。面板先读取全部群组、未分组列表和分区，再读取对应列表的原生信息。右键可粘贴图片、上下移动或改变父项。图片未下载时保留原记录，旧服务继续提供已有操作。
