# .github/

> L2 | 父级: ../AGENTS.md

- workflows/ci.yml：公开源码的 macOS 格式、串行替身测试（隔离共用主线程的 AppKit 用例）、本机发行构建、临时签名与许可检查；跳过仅修改 Air、官网和文档的提交。手动触发时额外执行 Universal 构建、最新稳定版连接器与动态发行锁核对及 DMG 打包；只读仓库权限，仅给手动构建与打包步骤提供临时 GH_TOKEN，供匿名查询失败时读取公开连接器版本。不安装或发布应用，不调用真实调速。
- pull_request_template.md：问题、最终行为、验证与未验证范围的贡献入口。

[PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
