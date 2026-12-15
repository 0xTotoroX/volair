# 参与 Vorsmate

欢迎提交问题报告、功能建议和 PR。较大的新模块请先在 Issue 中说明实际场景与界面成本；一次修改尽量围绕一个可验证的问题。

## 本地开发

使用 macOS、Xcode 26+ 与 Swift 6 / macOS SDK。应用目标系统为 macOS 14+，具体实测范围见[验证范围](docs/verification.md)。

### 日常开发版

首次从日常版切换时，先从菜单退出原 Vorsmate。之后每次修改源码，运行：

```sh
bash scripts/dev.sh
```

脚本增量编译，验证包成功后才退出并重开同一路径的开发实例。菜单栏标为「开发版」，应用沿用现有偏好、真实设备与固定路径的「登录时启动」开关。开发版不检查应用内更新，也不替换 `/Applications` 里的安装。构建失败时，正在运行的开发版继续工作。要回日常版，先退出开发版，再打开已安装的应用。

日常工作树还有正在编辑的改动时，可以在同一仓库的已验收工作树运行 `bash scripts/dev.sh --reload-at "/日常工作树的绝对路径"`。构建使用当前工作树的源码，重开目标工作树原有的开发版，并从构建工作树解析连接器归档。隔离 worktree 可通过 `REMINDERS_CONNECTOR_ARCHIVE` 指定独立仓库导出的 ZIP。

要让风扇助手随开发版更新，在仓库根目录运行以下两条命令。

```sh
git config --local vorsmate.signIdentity '证书名称或指纹'
git config --local vorsmate.followFanHelper true
```

使用原签名团队的 Apple 证书。之后照常运行 `bash scripts/dev.sh`。助手或服务描述有变化，或应答来自旧包时，脚本先交回系统调速，通过 macOS 重新登记开发包中的助手，再核对应答进程的签名和路径。若 macOS 要求批准，在「系统设置 → 通用 → 登录项与扩展」允许 Vorsmate 的后台服务。应用可先运行，脚本会报告助手仍在等待。开发包只向本次构建签名匹配的助手发送日常控制请求。仅需预览时使用下方的 `--build-only`。未配置跟随时保留原有助手策略，临时签名仅供风扇监控。

### 隔离验收与发版

```sh
swift test --explicit-target-dependency-import-check error
bash scripts/dev.sh --build-only
open -n artifacts/dev/build/Volair.app --args --preview
```

`--build-only` 生成独立验收包，预览只使用模拟设备。日常使用固定路径 `artifacts/dev/run/Volair.app`，同级配套包为 `VolairRemote.app`。决定发布时，给验收过、已设置正式版本号与构建号的提交打标签，再用 `bash scripts/prepare-release.sh vX.Y.Z` 独立构建该版本。发布步骤见[应用更新](docs/updates.md)。

使用仓库的 `.swift-format`：

```sh
xcrun swift-format format --in-place --recursive --configuration .swift-format Package.swift Sources Tests scripts/make-icon.swift
xcrun swift-format lint --strict --recursive --configuration .swift-format Package.swift Sources Tests scripts/make-icon.swift
```

CI 执行格式检查、测试、Universal 构建、临时签名、DMG 与许可检查。Universal 构建找不到本地 ZIP 时，从独立连接器的 GitHub Release 下载[固定的连接器归档](docs/updates.md#提醒事项连接器)。贡献者无需提供签名证书即可运行测试和预览；真实风扇调速需要自己的 Apple 签名与本机管理员授权。

## 修改与验证

- 保持输入 / 输出独立，尊重手动锁定、已有排序和用户数据。
- 系统行为优先使用 `SourceDriver` / `FanHardware` 替身验证；测试不得默认切换设备、录音、注册登录项或调整真实风扇。
- 风扇修改保留读数有效性、系统压力、范围校验、恢复责任和失联保护；未知型号的温度曲线需要独立核验。
- 界面改动先查[设计总纲](DESIGN.md#规则归属)，附受影响界面和操作结果。改共用规则时分别说明各端已验证和未验证的场景。
- 新增或调整菜单栏插件时，按[插件布局与操作规则](docs/design/patterns.md#菜单栏插件的布局与操作规则)选择控件，在[插件入口清单](docs/design/patterns.md#插件入口清单)核对或补充该模块。按[原生界面验收](docs/design/review.md)检查收起时的入口与必要的状态反馈。
- 修改 Air 浏览器扩展或 Obsidian 插件时，按 [Air 设计系统](air/DESIGN.md)选择对应的[宿主验收场景](air/DESIGN.md#按影响范围验收)。
- 维护受影响的源码契约与 `AGENTS.md` 地图。提交标题使用 Conventional Commits，例如 `fix(audio): retain the preferred microphone`。
- PR 写明解决的问题、最终行为、验证方法及尚未验证的部分。

不要提交本机设备 UID、个人配置、私人路径、签名凭据、证书或构建产物。`--inspect` 输出可能包含设备标识，应先删去这些字段。安全问题请走 [SECURITY.md](SECURITY.md) 的私密报告渠道。

自有贡献按项目 MIT License 提供。引入第三方代码时核实许可并保留原始版权与通知。
