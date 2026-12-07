# Everything 开发交接

Everything 是独立的 macOS 本地搜索应用，使用 macOS 27 SDK 构建，在 macOS 12 起运行。macOS 12 和 13 使用 AppKit 窗口，macOS 14 起使用 SwiftUI 完整工作区。活动窗口、`wx` 和远程服务共用 Rust 查询实现。先读 [README](README.md)、[功能差异](docs/COMPATIBILITY.md) 与[验收记录](docs/VALIDATION.md)、[液态玻璃指南](docs/LIQUID_GLASS_GUIDE.md)与[发行交接](CONTRIBUTING.md)。Windows 兼容结论按可重现行为逐项维护。

## 构建和定位

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
./scripts/verify.sh
./scripts/package.sh
```

`scripts/env.sh` 从 xcrun 取得 SDKROOT，设置部署目标，优先使用项目下的 Rust 工具链。构建输出位于 build/，依赖和缓存位于 .toolchains/、target/、.build/。Shell 中手动运行 Cargo 前先执行 `source scripts/env.sh`。SwiftPM 使用原生构建后端；切换后端、工具链或目标时，用 `xcrun vtool -show-build` 复核实际二进制。

发行素材见[资源索引](docs/RESOURCES.md)。公开构建使用 `scripts/public-release.sh`，三个附件位于 `build/release/<版本>/`。从 `scripts/publish-github.py --prepare-only` 复核带标签的公开源码与发行盘。私有开发历史和公开历史分别保存在独立 Git 仓库里。

| 要改什么 | 首选入口 |
| --- | --- |
| 原生窗口、键盘、系统服务 | Sources/EverythingMacNative/App.swift、ClassicApplication.swift、NativeStyles.swift、SystemIntegration.swift |
| 中文字排、字体注册、色彩、图标 | Typography.swift、WorkspaceView.swift、Resources/Fonts、Resources/AppIcon.icns；参见[品牌资料](docs/DESIGN.md) |
| 搜索栏、详情、表格、选择和分页 | SearchField.swift、DisplayPath.swift、SearchTools.swift、ResultsTable.swift、Engine.swift、LiveModel.swift |
| 搜索标签页、书签、宏和历史 | SearchTabs.swift、SearchLibrary.swift、LibraryTools.swift |
| 本机文件操作、批量重命名 | FileActions.swift、FileBatch.swift |
| 快照、挂载、排除规则、文件系统变化 | engine/search-cache/src/persistent.rs、mounts.rs，engine/fswalk/src/privacy.rs，bridge/src/live.rs、private_watch.rs |
| 语法、语义、结果集合和排序 | engine/everything-mac-syntax、engine/search-cache/src/query、sort_index.rs、bridge/src/sort.rs |
| 文件清单和导出 | engine/search-cache/src/file_list.rs、bridge/src/export.rs、CatalogActions.swift |
| C ABI 和本地查询接口 | Sources/CNative/include/everything_mac_native.h、bridge/src/lib.rs、bridge/src/ipc.rs |
| CLI、后台服务、HTTP/ETP | bridge/src/cli.rs、bin/monitor、bin/remote、bridge/src/service、SharingView.swift |

表格中的简写 Swift 文件都在 Sources/EverythingMacNative 下，Rust 相对路径以相应 crate 根为准。模块沿用了上游部分文件名。产品名、Bundle ID、数据目录和发行包属于本项目。

## 关键的不变量

- Swift 使用引擎串行队列。每次查询携带 generation 和取消 token。结果页、排序、可见行元数据和选区回调只有在其代次仍有效时才能发布。C 返回的缓冲区必须由 cn_buffer_free 释放。
- 扫描、替换索引和退出各自有生命周期。失败或取消时仍应能使用前一份有效索引。落盘使用现有的原子替换逻辑。默认配置写者共用 instance.lock。对照独立配置进行测试可避免改动实际用户索引。
- SlabIndex 可以重用。文件操作先解析保存的选区身份，尤其是实时更新后的改名、移动和废纸篓操作。离线 EFU 的虚拟祖先和 Windows 路径不能当成本机文件操作目标。
- 连续字面量优化只复用可证明为原结果子集的查询。新增运算符、大小写规则、类别、隐藏规则或排序后，同一夹具上比较完整搜索与优化路径的命中集合。空输入、取消、退格、大小写、同名跨目录和事件插入都值得覆盖。
- 正文和哈希按需读取。文件类型从打开的句柄再次确认。对离线清单保留原始属性和路径，适配层的真实文件读取能力分开处理。网络下载目录用能力句柄限制，索引查询范围与可下载目录是两个设置。
- 普通扫描、旧快照和后台目录观察共用 `fswalk::privacy`。目录名必须在读取属性、图标或子项之前分类。macOS 的递归 FSEvents 会在交付回调前检查路径，禁止对含隐私目录的整棵树订阅。目录通知与分批核对的回归入口是 `Tests/privacy_scope.py`。
- `PersonalFolderAccess.swift` 只在用户选择一个标准目录时主动请求其系统授权。授权记录绑定当前应用签名。单次授权只允许扩展所选目录，补建时共用启动恢复的隐私策略和旧索引。生效前仍检查本地卷、重定向和云端标记。
- 字体按进程从 Bundle 注册。修改字形时核对 PostScript 名称和实际 NSTextField / NSTableCellView 字体。主窗口使用系统玻璃材质，保留减少动态效果和降低透明度的分支。改搜索框时须从真实窗口比较占位、编辑和失焦三种字形的上下留白。截图测量入口为 SearchInkCheck.swift。
- GUI 书签和配置的新增字段需要兼容旧 JSON。网络或快照的接口变更要同步更新使用手册。新语法通常同时影响高级搜索、CLI、IPC 和协议服务，避免为不同入口各写一套解释器。

## 复现实例

```sh
work=$(mktemp -d -t everything-dev)
python3 Tests/make_fixture.py "$work/files" --visual
wx="$PWD/build/Everything.app/Contents/MacOS/wx"
"$wx" --index "$work/index.db" scan "$work/files"
"$wx" --index "$work/index.db" search 'ext:swift' -f json
"$PWD/build/Everything.app/Contents/MacOS/Everything" --index "$work/index.db" --ui-check "$work/window"
```

普通用户配置默认位于 `~/Library/Application Support/local.everything.finder`，其中 `everything-mac.db` 包含索引和事件游标，`preferences.json` 保存范围和外观，`search-library.json` 保存用户书签、最近搜索和隐藏结果。用 `EVERYTHING_PROFILE` 或 GUI 的 `--profile` 可切换隔离目录。源码树不存放个人索引、服务密码或用户工作目录的截图。

## 下一阶段的可验证目标

优先取得真实的 Windows 1.4 和 1.5 参考机，运行同一 EFU 与查询语料，逐条比较结果、缺值、排序和协议应答。之后可扩展多文件清单与本地索引联合、复杂属性与容器文档抽取、跨卷实时变更、完整偏好迁移、端到端 VoiceOver 验收。发布签名与公证需要发布者的 Apple 身份。本次运行环境、未测项目和测试入口见[验收记录](docs/VALIDATION.md)。
