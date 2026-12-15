# .github/

> L2 | 父级: ../AGENTS.md

- workflows/ci.yml：公开源码的 macOS 格式、串行替身测试（隔离共用主线程的 AppKit 用例）、Universal 构建、最新稳定版连接器与动态发行锁核对、临时签名、DMG 与许可检查；只读仓库权限，仅给构建与打包步骤提供临时 GH_TOKEN，供匿名查询失败时读取公开连接器版本。不安装或发布应用，不调用真实调速。
- pull_request_template.md：问题、最终行为、验证与未验证范围的贡献入口。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
