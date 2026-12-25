# Everything 开发交接

首次接手此仓库，先读 [AI 开发指南](docs/AGENT_GUIDE.md)。它提供可复现的构建、隔离试验、代码入口、验收和发行流程。按任务再读[工程设计](docs/ENGINEERING.md)、[原生 Liquid Glass 界面指南](docs/LIQUID_GLASS_GUIDE.md)、[功能兼容性](docs/COMPATIBILITY.md)、[验收基线](docs/VALIDATION.md)和[维护者发行流程](CONTRIBUTING.md)。

Everything 是独立的 macOS 本地搜索应用。公开构建面向 Apple Silicon，使用 macOS 27.x SDK，macOS 12–13 走 AppKit，macOS 14 起使用 SwiftUI 完整工作区，macOS 26 起启用原生 Liquid Glass。GUI、`wx` 和协议服务共用 Rust 查询实现。开始修改前记录工作树状态，并把需求写成用户可以复测的动作和结果。

[分章开发手册](docs/handbook/README.md) 解释实现和优化取舍。接到具体任务，可从 [routes.json](docs/handbook/routes.json) 选择相关的章节、源码和测试。文件路径相对仓库根。变更入口或示例后执行 `python3 Tests/handbook.py`，带 `--wx build/Everything.app/Contents/MacOS/wx` 可验证合成清单。

## 构建与验收

```sh
./scripts/bootstrap-rust.sh
EVERYTHING_BUNDLE_FONTS=0 ./scripts/build.sh
```

- 手动执行 macOS Cargo 命令前，从根目录执行 `source scripts/env.sh`。产物在 `build/`，依赖与缓存位于 `.toolchains/`、`target/`、`.build/`。实际部署目标以 `xcrun vtool -show-build` 为准。
- 快速验收用 `Tests/make_fixture.py`、随包的 `Contents/MacOS/wx` 和 `--ui-check`。全量本机检查用 `./scripts/verify.sh`，推荐从 [完整命令](docs/AGENT_GUIDE.md#第-5-步--选测试并保留证据)复制带短 `TMPDIR` 的版本。GitHub CI 验证可移植模块，原生界面需在已登录的 Mac 图形会话验收。
- 测试索引与配置放进独立临时目录，设置 `EVERYTHING_PROFILE` 或 `--profile`，正常启动试验同时设置合成扫描根。从构建目录启动验收，安装和系统权限按当次任务范围处理。

## 修改时保留的行为

- 异步查询走 Swift 串行引擎队列，携带 generation 和取消 token。检查结果页、排序、可见元数据和选区的代次。先消费 C 返回的 JSON，再用 `cn_buffer_free` 释放。使用有界分页。槽位和行号都可能重用，真实文件动作要解析保存的选区身份。
- 扫描、替换与退出保留前一份有效索引和原子快照写入。同一配置的写者共用 `instance.lock`。新 JSON 字段兼容旧配置，旧快照、EFU 的虚拟祖先和 Windows 路径保留既有语义。
- 普通扫描、快照恢复、目录补建和后台观察共用 `fswalk::privacy`。在读取属性、图标或子项前完成路径分类。个人目录授权须由用户选择触发，每次只补建选中的目录。版本更换引起的授权重新确认走应用和 macOS 权限流程。
- 搜索优化用同一夹具比较完整搜索和候选快路径的结果、顺序与缺值。正文和哈希按需读取。网络索引的可见范围与下载根分别配置，下载继续使用目录能力句柄。查询语义改动检查受影响的入口。
- SwiftUI 布局使用系统材质与辅助功能分支。AppKit 搜索编辑器负责真实焦点、选区和输入法组字。修改搜索框后从实际窗口检查首次键入、占位、组字、编辑和失焦。测试前确认应用路径和构建号。

## 公开交付

只有在任务包含发布时执行发布步骤。文档可以快进同步到公开 `main`。已发布的标签、源码归档、DMG 和校验文件成组保存。公开打包用 `./scripts/public-release.sh`，工件位于 `build/release/<版本>/`。用 `python3 scripts/publish-github.py --prepare-only` 验证源码标签、发行附件和只读挂载的安装盘。维护者的私有开发历史与公开历史分别保存在独立 Git 仓库。提交前核对目标、差异和公开文件范围。[资源索引](docs/RESOURCES.md) · [发行流程](CONTRIBUTING.md)
