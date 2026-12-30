# 奶找 AI 开发指南

面向第一次拿到仓库、需要接着做功能或修复缺陷的编程 Agent。以公开发行 `v1.1.6` 作为可复现基线。日常开发以当前分支为准，从一次用户能验证的行为开始，沿实际入口找到实现，修改后沿同一路径复测。[1.1.6 正式版](https://github.com/wondersus/Everything/releases/tag/v1.1.6)

第一次接手按本页构建。需要追踪算法、权限、窗口、跨语言接口、文件动作、优化依据或发行流程，打开[七章开发手册](handbook/README.md)。[任务索引](handbook/routes.json) 可按标识直接读取源码和验收入口。[十行示例](handbook/example.efu) 支持离线复现路径、排序与缺值问题。

## 把这段发给你的 AI

```text
请在当前 Everything 仓库完成：[填入需求]。
先读根目录 AGENTS.md 和 docs/AGENT_GUIDE.md，再按任务类型读对应源码与测试。
先用隔离配置复现，写下可观测的验收条件。沿现有实现改动并运行对应检查。
涉及窗口时，用构建出的 Everything.app 走真实的启动和交互路径。
最后给出改了什么、复现和测试命令、实际结果、哪些系统或场景尚未验证。
```

```text
Implement [the requested behavior] in this Everything checkout.
Read AGENTS.md and docs/AGENT_GUIDE.md first. Use the task map to pick the relevant code and tests.
Reproduce with an isolated profile, make the change through the existing entry points, and verify the same workflow.
For window or input changes, launch the built Everything.app and exercise the native controls.
Report the files changed, commands run, observed results, and any untested platforms or cases.
```

## 第 1 步 · 定任务和基线

应用显示名随系统语言变化，中文为「奶找」，英文为 Everything。代码和自动化通过 `local.everything.finder`、窗口标识或实际路径识别应用。升级时保持 `Everything.app`、主程序 `Everything`、`wx` 和索引目录不变。

1. 看 `git status --short --branch` 和 `git log -1 --oneline`，记录起点和已有改动。若任务提到发行版，同时记录应用版本、构建号与安装来源。
2. 把需求写成「入口 → 动作 → 结果」。例如「从访达打开奶找 → 键入 `海岸` → 搜索框从第一个字起接收输入，最终显示 `海岸田野笔记.md`」。先在原构建上跑一次，区分能复现的问题与待验证的假设。
3. 确认变动会经过哪些入口。UI 外观通常只涉及窗口。搜索语义可能同时影响 GUI、高级搜索、`wx`、本机接口和 HTTP/ETP。文件操作、权限、数据迁移各有独立边界，按本指南对应小节验收。
4. 保留工作区已有改动。每次选一条可验收路径，提交时只包含该需求涉及的内容。兼容性结论按平台、版本、输入和结果记录。Windows 对照需注明 Everything 1.4 或 1.5、同一份 EFU、匹配开关以及值缺失与排序规则。[兼容性清单](COMPATIBILITY.md)

## 第 2 步 · 从干净检出跑通

正式构建目标是 Apple Silicon。使用带 macOS 27.x SDK 的 Xcode 或 Command Line Tools，并准备 Git、Python 3 和首次拉取依赖的网络。SDK 是编译时环境，最低运行版本按包和二进制核对。macOS 12–13 使用 AppKit 窗口，macOS 14 起使用完整工作区，macOS 26 起使用系统 Liquid Glass。

以下命令都从仓库根目录执行。先确认终端是 `arm64`，`xcrun` 返回 27.x。

```sh
uname -m
xcrun --sdk macosx --show-sdk-version
python3 --version
./scripts/bootstrap-rust.sh
EVERYTHING_BUNDLE_FONTS=0 ./scripts/build.sh
```

`bootstrap-rust.sh` 按校验和安装项目固定的 Rust nightly。`build.sh` 先构建 Cargo 工作区里的 Rust 动态库，然后用 SwiftPM 原生构建后端编译窗口，装入 CLI 和资源并签名。产物是 `build/Everything.app`，可用 `EVERYTHING_BUILD_DIR` 另外指定。手动运行 Cargo 前在当前 macOS shell 执行 `source scripts/env.sh`。兼容性判断看项目声明、`xcrun vtool -show-build` 的实际结果和实机验收。

### 先通过无界面的冒烟测试

这一组命令使用短的临时路径。本机套接字对路径长度有限制，后续运行会用到同一目录。夹具会生成两份 Swift 文件和一份名为「海岸田野笔记.md」的 Markdown 文件。两条 `test` 都应退出 0，最后一条应返回两条 Swift 记录。

```sh
guide_lab=$(mktemp -d /private/tmp/everything-dev.XXXXXXXX)
app="$PWD/build/Everything.app"
wx="$app/Contents/MacOS/wx"

python3 Tests/make_fixture.py "$guide_lab/files" --visual
"$wx" --version
"$wx" --index "$guide_lab/visual.db" scan "$guide_lab/files"
test "$("$wx" --index "$guide_lab/visual.db" search 'ext:swift' --count)" = 2
test "$("$wx" --index "$guide_lab/visual.db" search 'exact:海岸田野笔记.md' --count)" = 1
"$wx" --index "$guide_lab/visual.db" search 'ext:swift' -f json
```

### 再启动一扇真实的测试窗口

在已登录的 macOS 图形会话中，继续使用上面的变量。下方窗口诊断打开独立快照，结束后退出并写出 JSON 与截图。用 `open -n -W` 让 LaunchServices 启动独立实例并等它退出。进程正常退出不能证明测试成功，必须核对本次运行新生成的报告。

```sh
open -n -W "$app" --args --profile "$guide_lab/ui-profile" \
  --index "$guide_lab/visual.db" --ui-check "$guide_lab/window"
python3 - "$guide_lab/window" <<'PY'
import json
from pathlib import Path
import sys

output = Path(sys.argv[1])
error = output / "error.txt"
if error.exists():
    raise SystemExit(error.read_text())
checks = json.loads((output / "ui-check.json").read_text())
assert "The launch window accepts search keystrokes without a click" in checks
assert (output / "field-geometry.json").is_file()
print(f"{len(checks)} native window checks passed")
PY
```

要诊断正常启动、保存、退出或本机套接字，优先使用 `python3 Tests/live_profile.py "$app"`。它创建独立配置和扫描根，跑完自动退出。做手动试验前给测试配置写明合成目录的 `root`，再用 `open -n "$app" --args --profile <配置目录>` 启动。查询该实例时使用同一目录作为 `EVERYTHING_PROFILE`，然后运行 `"$wx" live <查询>`。空白生产配置的默认扫描根是 `/`，所以只换配置目录还不足以约束扫描范围。

### 验证经典窗口

先用 `--classic-ui --profile "$lab/classic-profile" --index "$lab/folders.db"` 检查真实交互，使用合成索引。隔离配置不会抢占日常的全局快捷键。自动检查可沿用 `scripts/verify.sh` 的 `--classic-check` 入口。若需复核缩放、空状态、组字与远距离翻页，在 macOS 14 及以上传入 `--classic-check "$lab/classic.json" --classic-screens "$lab/classic-shots"`，同时指定 `--index`。用包含 `Coding`、`coding-draft`、`older-coding` 三个文件夹、`海岸田野笔记.md` 和超过 1,024 项的本地文件夹快照。检查目录中的明暗、组字、空态、窄窗、还原、模糊与帮助图，并确认 JSON 的 `error` 为空。使用台前调度时让测试窗口保持前台。兼容分支实窗验证和目标系统实机验证需分别报告。

### 只有 Linux 环境时

先装好 `rust-toolchain.toml` 指定的工具链，再运行仓库 CI 的可移植检查。把原生构建、窗口、TCC 权限与打包结果报告为待在 macOS 上验证。

```sh
cargo test --locked -p everything-mac-syntax -p search-cancel
python3 Tests/release_contract.py --public
```

## 第 3 步 · 按症状找代码

Swift 文件短名均位于 [Sources/EverythingMacNative](../Sources/EverythingMacNative)。Rust 路径从仓库根目录起算。

| 要改什么 | 先看哪里 | 从哪里验收 |
| --- | --- | --- |
| 冷启动、打开即输入、窗口重开、全局快捷键 | `App.swift`、`AppWindows.swift`、`ActivationShortcut.swift`、`SystemIntegration.swift`、`ClassicApplication.swift`、`ClassicWorkspace.swift` | Finder 或 `open` 冷启动，直接键入，关闭窗口后重新打开，检查设置窗口和快捷键 |
| 搜索框、中文输入、材质、侧栏、详情、设置 | `SearchField.swift`、`SearchHeaderStyle.swift`、`NativeStyles.swift`、`WorkspaceView.swift`、`SidebarSelection.swift`、`Preferences.swift`、`Typography.swift` | `WorkspaceCheck.swift`、`SearchInkCheck.swift`、`SidebarMotionCheck.swift` 和下文界面验收 |
| 搜索语法、相关性、目录查询、范围与高亮 | [语法 crate](../engine/everything-mac-syntax)、[`cache.rs`](../engine/search-cache/src/cache.rs)、[`query.rs`](../engine/search-cache/src/query.rs)、[`sort_index.rs`](../engine/search-cache/src/sort_index.rs)、[`sort.rs`](../bridge/src/sort.rs)、`SearchTools.swift` | 先用 `wx search` 对照同一快照或 EFU 的数量、全路径、顺序和缺值，再复测所涉及的入口 |
| 分页、排序、元数据、选区、结果区状态 | `NativeIndex.swift`、`RowDelivery.swift`、`ResultPages.swift`、`SearchState.swift`、`Engine.swift`、`LiveModel.swift`、`RowMetadata.swift`、`ResultsTable.swift`、`DisplayPath.swift` | 快速输入和退格、查询切换时滚动、上下键、同名项实时改名后操作原选区 |
| 标签、历史、书签、宏和隐藏项 | `SearchTabs.swift`、`SearchLibrary.swift`、`LibraryTools.swift` | 两个标签页独立恢复状态，重启读旧 JSON，覆盖加引号的宏和恢复隐藏项 |
| 本地文件操作、批量改名与冲突 | `FileActions.swift`、`FileBatch.swift` | 合成目录中检查重名、部分完成、回退、过期选区，以及 EFU 文件动作防护 |
| 扫描、卷、快照、实时更新、个人目录 | [隐私规则](../engine/fswalk/src/privacy.rs)、[`persistent.rs`](../engine/search-cache/src/persistent.rs)、[`mounts.rs`](../engine/search-cache/src/mounts.rs)、[`live.rs`](../bridge/src/live.rs)、[`private_watch.rs`](../bridge/src/private_watch.rs)、`LiveModel.swift`、`PersonalFolderAccess.swift`、`FullDiskAccessReminder.swift` | `Tests/privacy_scope.py`、`Tests/personal_scope_open.py`、`Tests/watch.py`、`Tests/live_profile.py` |
| EFU、导出、C 接口、CLI、HTTP/ETP | [C 头文件](../Sources/CNative/include/everything_mac_native.h)、[`lib.rs`](../bridge/src/lib.rs)、[`ipc.rs`](../bridge/src/ipc.rs)、[`cli.rs`](../bridge/src/cli.rs)、[服务层](../bridge/src/service)、[`file_list.rs`](../engine/search-cache/src/file_list.rs)、[`export.rs`](../bridge/src/export.rs)、`CatalogActions.swift`、`SharingView.swift` | `Tests/interchange.py`、`Tests/live_profile.py`，接口输入和输出例子见手册 |
| 图标、字体、包、公开下载 | [Resources](../Resources)、[构建脚本](../scripts/build.sh)、[公开打包脚本](../scripts/public-release.sh)、[发行契约检查](../Tests/release_contract.py) | 核对 Bundle ID、签名、Mach-O、最终挂载的应用和下载校验和 |

## 第 4 步 · 沿数据流修改

```text
键盘或筛选操作
  -> 原生搜索框 / SwiftUI 状态 / Model
  -> Swift 串行引擎队列
  -> C ABI / Rust 解析、索引查询、排序
  -> 代次与有界分页 / AppKit 结果表

文件变化
  -> 文件系统通知与目录核对 / 同一套隐私规则
  -> 批量应用到当前索引 / 推进可保存游标
  -> 刷新受影响的结果与元数据 / 原子保存快照
```

### 搜索和表格

- 解析与求值分别从 `engine/everything-mac-syntax` 和 `engine/search-cache` 入手。活动 GUI、`wx` 和协议服务共用引擎，GUI 书签宏、隐藏项、当前选区和排序属于窗口上下文。`wx search` 读取指定快照或 EFU，`wx live` 查询指定配置的运行实例，服务查询还可能读取保存的快照。选择对的入口和输出格式做差分。
- 检查 `Model.changed()`、`submit()` 与结果回调。搜索使用 generation 和取消 token。分页、排序、可见元数据或选区结果发布前要验证其仍对应当前索引和结果代次。C 返回的 JSON 先复制或解码，再调用 `cn_buffer_free`。C ABI 的结果页上限为 256 行，GUI 的常用页大小为 128，避免把完整结果交给 SwiftUI。引擎关闭需要等串行队列上的工作完成。
- 区分「还在载入／查询／补建」和「当前代次完成且零条」。背景更新可以保留真实命中。可见行号会因排序和实时更新改变，`SlabIndex` 的槽位也可能重用。执行改名、移动、拷贝和废纸篓前，使用现有的选区身份解析。离线 EFU 的 Windows 路径和虚拟祖先只能按清单语义处理。
- 性能改动先保语义。快速连续搜索仅在能证明新匹配是旧候选集合的子集时复用。用同一夹具对照完整搜索，覆盖空输入、取消、退格、大小写、变音符号、Unicode 组合字符、同名跨目录、切换范围与排序、实时插入及重启后的旧快照。正文和摘要按需读取，并从打开的文件句柄确认类型。详细机制及已有对照见[工程设计](ENGINEERING.md)和[验收记录](VALIDATION.md)。

### 索引、权限与持久化

- 真正的用户资料通常位于 `~/Library/Application Support/local.everything.finder/`。其中 `everything-mac.db` 是索引和事件游标，`preferences.json` 保存设置，`search-library.json` 保存书签、历史和隐藏记录，`local-folder-access.json` 保存与当前签名绑定的目录授权记录。迁移入口在 `IndexLocation.swift` 和 `bridge/src/profile.rs`。测试读写用隔离目录与合成记录，迁移用旧格式的副本。
- 一个配置共用 `instance.lock`。GUI 和 `wx watch` 都是写者，`wx live` 通过该配置的 `search.sock` 向运行实例查询。启动第二个写者前先关闭原实例或指定独立配置。扫描或索引替换失败时继续保留有效快照，保存沿用原子替换。后台目录读取和结构变化应用分开，游标只推进到已确认的边界，重启要验证离线补录。
- 扫描、快照恢复、目录补建、实时观察共用 `fswalk::privacy`。先按目录名分类，再访问属性、图标和目录项。递归监控可能在事件交付前就触及私有位置，保留 `private_watch.rs` 的单目录监听和分批核对。检查 Finder 路径与 Data 卷别名、外置卷、重定向、iCloud 标记、图库包和排除后重新包含的路径。
- 桌面、文稿、下载、影片、音乐、图片各有独立授权入口。普通媒体文件与应用管理的资料库分开验证。应用程序要能命中名称，包内文件不得进入本地索引。一次确认只补建该目录。ad-hoc 签名的代码哈希改变后，即使系统还记得许可，应用里的旧授权记录也可能需要重新确认。若启动后桌面缺失，先判断权限状态和补建进度，再试明确的路径查询。通过应用授权流程和 macOS 系统权限界面取得授权，让应用生成对应记录。单独测无权限、请求被拒、已有旧索引、重新授权和重启五条路径。
- 新偏好和保存状态要兼容缺字段的旧 JSON。修改 EFU 或协议时保留路径拼写、标准列和 FILETIME 的行为，测试缺值、双引号、引号内逗号与非 ASCII 文件名。HTTP/ETP 的索引可见范围与下载根分别配置。下载继续通过已有目录能力句柄，测试默认仅本机和显式共享目录，避免把真实用户索引作为服务夹具。[接口与搜索范围](USER_GUIDE.md)

### 原生 Liquid Glass、键盘和中文输入

1. 先读[项目的界面指南](LIQUID_GLASS_GUIDE.md)。主窗口用 SwiftUI 安排结构，用 AppKit 接管搜索编辑器和结果表；设置界面是独立窗口。复用 `NativeStyles.swift` 的 `everythingButtonStyle`、`EverythingSegments` 和编辑器样式，保留原生玻璃、旧系统材质和降低透明度时的实色。辅以[独立 Liquid Glass 工作流及可选 Codex Skill](https://github.com/wondersus/liquid-glass-agent-playbook)。
2. 冷启动检查 `WindowReader` → `AppDelegate.startIfReady()` → `showWindow()` → 实际 `NSWindow.firstResponder`。经典窗口从 `ClassicApplication` 进入。两端共用 `FullDiskAccessReminder`。只有明确选择按钮才创建配置内的 `full-disk-onboarding-v2`。旧标记、偏好、索引和探测结果都不能代表已看过指南。用空临时配置测首启，用同一配置测再次打开。需要跳过引导的自动化只在其独立配置内预置新标记。检查引导的键盘操作、关闭后的输入、从 Dock 恢复、关窗重开、设置窗口和减少动态效果。
3. 搜索框保持同一个 AppKit 宿主和编辑器。第一个 marked character 进入 TextStorage 时隐藏占位文字，组合时让输入法处理候选键，提交后再用查询。检验空占位、正在组字、选字、取消、失焦和清除。将中英文混排、首次点击、长路径和窄窗口列入回归。沿用 `SearchInkCheck.swift` 的实窗测量，在现有检查中比较墨迹中心偏差（不超过 1 pt）、对比度（至少 4.5）以及图标、编辑区、清除按钮的净距。
4. 在浅色、深色、失焦和窄窗检查侧栏和详情。宽窗详情滑出，窄窗用弹层，减少动态效果时验证转场分支。检查键盘可达和 Accessibility 语义。修改字体时，用 PostScript 名称核对实际 NSTextField 和 NSTableCellView 的字重。公开版可在没有随包字体时构建，已安装 Smartisan Compact CNS 时可以使用它。测试真实系统字体回退时，用未安装该字体的环境。

## 第 5 步 · 选测试并保留证据

涉及 Swift / Rust 交界、滚动与保存时，在构建后运行 `./Tests/native_properties.sh build/Everything.app`。它从源码编译同一套队列和分页实现，用合成文件、稀疏文件和 EFU 对照两种接口，模拟连续选择、保存失败、恢复和重开。配套的 `python3 Tests/released_gui.py build/Everything.app` 在当前图形会话运行经典窗口，macOS 14 起还会运行完整工作区与功能检查。需要复核旧系统时，使用 [手动验收工作流](../.github/workflows/release-mac.yml)，输入已发布版本号与安装盘 SHA-256。区分真实系统版本、兼容分支与最低部署目标。

**重扫与空闲诊断的范围**。`--rescan-check` 和 `--idle-check` 会另外读一遍保存的偏好。即使传入合成快照和临时配置路径，缺省扫描根仍可能是 `/`。先在空的测试配置目录写入 `preferences.json`，让 `root` 等于构建快照时使用的合成目录的真实绝对路径，并把 `shortcutEnabled` 设为 `false`。启动进程时将 `EVERYTHING_PROFILE` 与 `--profile` 指向这个目录。核对报告中的载入条目数与合成样本相符，缺失配置、范围错误或异常计数的报告不得用于比较。

| 改动类型 | 最小可交付的验收 |
| --- | --- |
| 窗口、焦点、布局、材料 | 跑第 2 步的实窗检查，检查 `ui-check.json`、`field-geometry.json` 和相关截图。对实际改善的交互再走一遍键盘或鼠标路径。老系统的 AppKit 分支用 `--classic-check`，手动复核选中行文字居中、右键保留多选、拖到访达、回车打开和空格预览。新系统上跑分支和旧系统实机验收分别记录。 |
| 查询、排序和连续键入 | `source scripts/env.sh` 后跑 `cargo test --locked -p everything-mac-syntax -p search-cache`。用同一夹具比整份有序结果与分页，验证取消、退格、范围开关和实时插入。从实际入口复测所改功能。 |
| 权限、扫描、监控与恢复 | 按第 3 步选隐私和监控测试。用合成的普通目录和禁止访问的目录检验。覆盖创建、移动、删除、离线变化、权限撤销或补建及取消重试。 |
| 文件清单、导出、IPC 或服务 | 跑 `Tests/interchange.py` 或 `Tests/live_profile.py`。验证条数、分页、缺值与代表性结果，也查错误输入和离线文件动作边界。 |
| 性能和资源占用 | 同一硬件、系统、SDK、输入、索引、线程数和构建模式，交错跑基线和候选，并单独记冷启动。先比结果再计时。分别报告引擎耗时、键入到首屏绘制、峰值 RSS 和磁盘占用，附 p50／p95 或明确的采样统计。 |
| 文档、构建和发行 | 文档改动核对所有路径、命令与链接。涉及包或构建则核对 `Info.plist`、实际 Mach-O、资源、签名、源码归档和公开附件。使用实际发布的 DMG 复测正常启动。 |

需要全量本机验收时运行下列命令。使用短路径是为了通过 Unix domain socket 的长度限制，也便于找到测试生成的目录。测试结束后可按需保留有用报告，清理该次命令创建的目录。

```sh
verify_tmp=$(mktemp -d /private/tmp/everything-test.XXXXXXXX)
TMPDIR="$verify_tmp" EVERYTHING_BUNDLE_FONTS=0 ./scripts/verify.sh
```

`verify.sh` 会构建、运行 Rust 工作区、调用 CLI、权限与实时接口测试，并通过 LaunchServices 检查图标、窗口、功能和兼容分支。只想重跑其中一项时，优先沿用脚本里的命令、夹具和输出断言。单次验证只测一个 GUI 构建，并放在空闲图形会话。检查日志缺失、异常退出和超时都属于未取得通过证据。推送时运行的 CI 覆盖可移植用例。另可手动运行 [Mac 发行验证](../.github/workflows/release-mac.yml)，输入已发布的三段式版本号和安装盘的 SHA-256。此工作流在 Apple Silicon 的 macOS 15 上只读挂载 DMG 并校验签名，逐个启动两个窗口。托管环境可能无法取得 SwiftUI 辅助功能元素。若发生超时，保留失败项并用已登录的真实 Mac 复查。

性能工作从 [验收记录中的复现命令](VALIDATION.md#复现)开始。例如 `Tests/benchmark_prefix.py` 接收两份构建的 Rust 动态库，先做搜索结果逐页差分，再计时。实际键入延迟用 `--benchmark`，可见结果首屏绘制与引擎返回时间分别记录。真实窗口还受输入延迟设置、可见行与操作系统调度影响。

### 遇到问题时的最短排查

| 看到什么 | 先区分什么 |
| --- | --- |
| `xcrun` 返回了其他 SDK | 查 `xcode-select -p` 与 `xcrun --sdk macosx --show-sdk-version`。可在该条构建命令上设 `DEVELOPER_DIR` 选择正确的开发工具。 |
| 命令行提示套接字路径过长，或 `wx live` 连不上 | 用 `/private/tmp` 下的短测试路径，确认 GUI 与 CLI 的配置相同、写实例已启动。离线索引用 `wx --index <文件> search`。 |
| 桌面路径在 CLI 或 UI 中没出现 | 先区分当前查询使用保存快照、实时索引还是 EFU。检查「桌面未加入索引」、签名变动与补建进度，然后比较同一配置的两个入口。 |
| 能构建却没跑对窗口 | 确认活跃进程的 App 路径与构建号，确认 LaunchServices 的 `-n`、实际第一响应者、焦点和弹层。用对应的 JSON 结果判断测试是否真的跑完。 |
| 排序表看起来正确，偶发文件操作错项 | 用同名文件跨目录构造小夹具，在结果分页、实时改名和表重排之间检查原选区身份，并在合成文件上执行操作。 |
| 公开标签或附件的 SHA 不符 | 停止该次发布。检查包是否从对应标签和正确源码树构建，再校验 DMG 内的实际资源、源码归档和远端摘要。 |

## 第 6 步 · 交接、提交和发行

1. 汇报用户能复测的结果。附入口、精确输入、关键文件、验证命令和观察到的输出。区分「通过」「失败」和「缺环境未运行」。性能数字附基线、工作负载和原始结果。截图、录屏、测试数据、日志保持合成并去除私有信息。
2. 行为有变时，更新对应的[使用手册](USER_GUIDE.md)、[查询范例](EXAMPLES.md)或[兼容性表](COMPATIBILITY.md)。修复和性能对照可补到[验收记录](VALIDATION.md)。图标、字体、测试用数据库和安装盘的公开边界见[资源索引](RESOURCES.md)及[源码许可](ORIGINS.md)。提交前跑 `git diff --check` 和 `python3 Tests/release_contract.py --public`。
3. 开发者可从公开仓库的分支或 fork 提交 PR。发布者的开发库与公开库是独立历史，推送前核对目标。文档更新可正常进入 `main`，发布新二进制时用新版本号和标签。已发布标签、源码归档、DMG 与校验文件是一组固定证据。[维护者发行流程](../CONTRIBUTING.md)
4. 经维护者授权发布时，按现有脚本生成 `build/release/<版本>/` 的三项附件。先本地复核，再确认 GitHub 标记的版本、公开下载、SHA-256、源码标签与只读挂载的实际应用。公开版采用 ad-hoc 签名，只有实际取得 Apple Developer ID 签名与公证后才更改下载说明。

每次交接可以用这四行结束。

```text
完成：用户现在可以从 [入口] 执行 [操作]，得到 [可观察结果]。
改动：[关键源码及行为约定]。
验证：[实际命令、构建版本、运行环境、结果或证据位置]。
待验：[具体未覆盖的平台、权限状态或测试情形]。
```
