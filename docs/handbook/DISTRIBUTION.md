# 从公开源码到安装盘与官网

[全书目录](README.md) · [第一次构建](../AGENT_GUIDE.md) · [维护者流程](../../CONTRIBUTING.md) · [发行记录](../RELEASE.md) · [站点说明](../../site/README.md)

从 GitHub 下载源码的开发者可以独立构建奶找。维护者发布新版本还要对齐三份材料，分别是公开 Git 标签、用户实际下载的三个附件、两个站点的下载入口。本章说明每项检查能证明什么，以及在哪一步出错后可以安全恢复。

| 任务 | 最短路径 | 应留下的证据 |
| --- | --- | --- |
| 从公开源码编译或修复链接 | [构建与封装](#构建与封装) | 工具链、三个二进制的架构与最低版本、签名检查 |
| 换图标、字体或依赖 | [公开资源边界](#公开资源边界) | 素材来源、摘要、第三方声明、公开包文件清单 |
| 准备新版本 | [发布前核对](#发布前核对) → [双历史和发行盘](#双历史和发行盘) | 开发提交、公开标签及树、三个附件摘要 |
| 发布中断、远端有独立修改 | [发布与恢复](#发布与恢复) | 远端分支、标签、草稿和已验证附件的实际状态 |
| 只改产品文案或同步安装包 | [两套站点](#两套站点) | 实际部署来源、双语页面和下载校验结果 |

## 构建与封装

### 从干净检出开始

以下命令从仓库根运行。Git 源码归档解压后也能编译。涉及 `git ls-files`、历史重建和标签的命令需要完整 Git 仓库。公开目标为 Apple Silicon，先确认终端运行在 arm64 下，选中的开发工具提供 macOS 27.x SDK。

```sh
uname -m
xcrun --sdk macosx --show-sdk-version
xcrun --sdk macosx --show-sdk-path
swift --version
```

首次准备 Rust 时，[bootstrap-rust.sh](../../scripts/bootstrap-rust.sh) 从 Rust 官方下载对应架构的安装器与校验文件，验证 SHA-256 后把工具链装进项目的 `.toolchains/`，不修改用户登录脚本。已准备好匹配的环境时可跳过第一行。首次构建还可能下载 [Cargo.lock](../../Cargo.lock) 固定的依赖。

```sh
./scripts/bootstrap-rust.sh
EVERYTHING_BUNDLE_FONTS=0 ./scripts/build.sh
```

手动运行 Cargo 前先在项目根执行 `source scripts/env.sh`。它检查 SDK、选取本地工具链、保留 Rust 过程宏需要的元数据。[rust-toolchain.toml](../../rust-toolchain.toml) 固定 `nightly-2025-12-11`，升级时同步检查启动脚本和工作区测试。不要为了一台机器的构建方便改掉项目支持的系统范围。

### 跟踪一个应用包

[build.sh](../../scripts/build.sh) 先用锁定依赖编译 `everything-native` 动态库。发行配置开启 Thin LTO，通常使用一个代码生成单元，`search-cache` 单独使用 16 个。SwiftPM 使用原生构建系统、`.build/native` 与 `-Osize`。它无法单靠链接器搜索路径感知 Rust 库内容更新，脚本会在动态库比 GUI 可执行文件更新时移走旧链接产物，让 SwiftPM 重新链接。修改这段成本优化时，用一个会改变 CLI 和 GUI 共同可见行为的桥接改动验证两端，避免只验编译成功。

默认产物位于 `build/Everything.app`。`EVERYTHING_BUILD_DIR` 只指定最终包输出位置，Cargo 与 SwiftPM 的中间目录仍然共用。并行跑两个指向不同输出目录的构建仍可能争用同一批中间文件。

| 包内相对位置 | 生成来源和职责 |
| --- | --- |
| `Contents/MacOS/Everything` | [Package.swift](../../Package.swift) 编译的 Swift 桌面程序，经 `strip -S -x` 输出 |
| `Contents/MacOS/wx` | [wx_main.c](../../Sources/CNative/wx_main.c) 由 clang 针对 arm64 构建，复用相同 Rust 动态库 |
| `Contents/Frameworks/libeverything_native.dylib` | 从 `target/release` 精简复制，[bridge/build.rs](../../bridge/build.rs) 设置安装名和 CLI 版本 |
| `Contents/Info.plist` | 从 [Info.plist](../../Resources/Info.plist) 复制，再写入实际选用的 `DTSDKName` |
| `Contents/Resources/*.lproj/` | 从 `Resources/` 复制 `zh-Hans`、`zh-Hant`、`en` 三套 `InfoPlist.strings` 与 `ServicesMenu.strings`，分别提供应用名称和服务菜单文案 |
| `Contents/Resources/` | 许可、声明、图标和指定手册。构建脚本逐项复制，新加到 docs 的文件不会自动进入应用 |

在只读挂载的 DMG 中核对本地化资源。简体、繁体中文下的应用显示名应为「奶找」，英文为 Everything。安装包文件名、`Everything.app`、可执行文件及 `local.everything.finder` 均保持原值。

两个入口都从 `@executable_path/../Frameworks` 找 `@rpath/libeverything_native.dylib`。单独复制 `wx` 到别处会破坏这层相对位置。先用随包路径复现加载失败。若要加新动态库，同步检查其安装名、加载路径、目标系统、打包位置及签名顺序。

### 编译 SDK、最低系统和运行分支

[env.sh](../../scripts/env.sh) 的 `MACOSX_DEPLOYMENT_TARGET=11.0` 用于底层构建，Swift 包平台和 `LSMinimumSystemVersion` 声明应用整体最低为 12.0。编译所用 SDK 是第三个独立值。逐个检查实际 Mach-O 的 `minos` 不高于应用最低系统、架构含目标架构、加载项能在安装位置解析。

```sh
app="${EVERYTHING_BUILD_DIR:-build}/Everything.app"
for file in MacOS/Everything MacOS/wx Frameworks/libeverything_native.dylib
do
  binary="$app/Contents/$file"
  lipo -archs "$binary"
  xcrun vtool -show-build "$binary"
  otool -L "$binary"
done
plutil -p "$app/Contents/Info.plist"
"$app/Contents/MacOS/wx" --version
codesign --verify --deep --strict "$app"
```

[Main.main](../../Sources/EverythingMacNative/App.swift) 在 macOS 12–13 使用 AppKit 经典窗口，14 起进入完整工作区，14–15 使用标准材质，26 起按可用性启用原生 Liquid Glass。新增系统 API 时要同时检查声明可用性和实际运行分支。新系统上用 `--classic-check` 可验证经典代码路径，无法证明旧系统的动态链接器、权限提示或真实渲染表现。交付记录将实机系统版本和仅做过静态检查的版本分列。

脚本在资源写完后先对 Rust 动态库签名，再用 `codesign --force --sign -` 签整个应用，随后执行严格验证。公开构建采用 ad-hoc 签名，尚未完成 Apple 公证。签名验证能发现已签包发生改动，不能代替 Developer ID 身份、公证或从浏览器下载后的首次启动测试。若改走正式签名，应在最终产物计算摘要前完成所需签名、公证和票据装订，并在只读挂载的成品上重新验证。重签还可能影响本机记录的单目录授权，迁移时留意[权限与覆盖](INDEX.md#授权与路径边界)。

## 公开资源边界

- **字体。** [Typography.swift](../../Sources/EverythingMacNative/Typography.swift) 按 PostScript 名查找 Smartisan Compact CNS 的 Regular、Medium、Bold，缺少的字重回退到对应系统字体。私有构建可从 `Resources/Fonts/` 拷贝三份 TTF，按进程注册。公开构建显式传 `EVERYTHING_BUNDLE_FONTS=0`。在一台装有字体的机器上看到定制字形，不能证明包里含字体。检查成品清单，另验系统字体下的搜索框、表格和混排。
- **图标。** [AppIcon.icns](../../Resources/AppIcon.icns) 供系统使用，[Brand-64.png](../../Resources/Brand-64.png) 给应用内和 HTTP 页提供透明角色。替换时按[图标说明](../DESIGN.md#角色图标)核对画布、透明边距和实际显示，再更新发行检查里的两份 SHA-256。中英文 README、GitHub Pages、独立站和录屏封面使用各自尺寸的展示素材，需逐处确认。
- **许可证。** 保留 [LICENSE](../../LICENSE)、[上游来源](../ORIGINS.md) 和 [第三方声明](../../Resources/THIRD_PARTY_NOTICES.txt)。项目代码许可不能替代字体、插画或录屏各自的分发依据。新增依赖后，[notices.py](../../scripts/notices.py) 从 Darwin 主机的锁定依赖图出发，沿非开发依赖收集许可文本，缺少时还会查找项目内的上游许可副本。用临时输出先看差异，缺失的声明应核对具体版本再补齐。
- **展示数据。** 公开截图、录屏和可下载的示例使用合成夹具。检查用户姓名、文件名、通知、路径、历史、图像元数据和压缩包成员。路径过滤无法检查图片上的文字。采集方式见[资源索引](../RESOURCES.md)。

```sh
source scripts/env.sh
mkdir -p build
python3 scripts/notices.py build/notices-review.txt
diff -u Resources/THIRD_PARTY_NOTICES.txt build/notices-review.txt
```

## 发布前核对

正式版从 [Resources/Info.plist](../../Resources/Info.plist) 取 `CFBundleShortVersionString`，按三段数字构造 `vX.Y.Z`。同时递增 `CFBundleVersion` 并核对最终包。Rust 构建脚本从 XML 文本提取版本，改成二进制 plist 或移动版本键的值时要先调整解析。发行说明的第一条版本二级标题必须与本次版本一致，脚本会截取到下个版本标题之前。同步更新[中文首页](../../README.md)、[英文首页](../../README.en.md)和两个站点。

```sh
git status --short
git diff --check
git diff --cached --check
git ls-files -- Resources/Fonts design site
python3 Tests/release_contract.py --public
python3 scripts/prepare-site.py --check
```

[release_contract.py](../../Tests/release_contract.py) 不带 `--source` 时对公开构建检查 Git 跟踪路径，传入归档后改为核对成员、顶层前缀和必需文件。加 `--app` 后还检查应用身份、图标、指定文档字节、CLI 版本和三个二进制。构建号、全部语言链接、真实可用系统以及任意新增资源仍需单独复核。

提交前逐项审阅新增文件与暂存内容。尤其留意未跟踪但会被编译或复制的文件。[public_history.py](../../scripts/public_history.py) 的干净检查关闭了未跟踪文件报告。源码归档来自 Git 树，安装包却从开发工作目录构建，这两份输入可能因此不一致。可靠做法是从相同提交的干净检出制作公开版。仓库检查通过后，在已登录的 Mac 图形会话中按[验收步骤](../AGENT_GUIDE.md)运行一次 `EVERYTHING_BUNDLE_FONTS=0 ./scripts/verify.sh`。它包含 Rust、CLI、实时索引、权限夹具、窗口、经典模式和签名检查。[便携 CI](../../.github/workflows/checks.yml) 覆盖其配置列出的模块和静态契约，不能替代原生验收。

## 双历史和发行盘

### 为什么会有不同的提交号

维护者的开发仓库可能保留早期素材和私有工作提交。公开仓库从可分发快照独立生成。**不要把开发仓库的整个分支或所有本地标签直接推到公共远端。** 普通贡献者在公开仓库的克隆里提交补丁即可，无需重建维护者的私有历史。

1. `public_history.prepare()` 从版本得出目标标签。若当前历史已包含此标签就取标签，否则用 HEAD。同名标签出现在另一条未合并历史上会中止。脚本收集合入 HEAD、从 `v0.16.0` 起且低于目标版本的三段式标签，按数字顺序处理。
2. 每个版本经 `git archive` 导出，逐项校验后还会核对归档里的版本号。只接受普通文件和目录。`check_path` 将目录分量转为小写后检查，拒绝任何层级的 `.trae`、项目根下的 `site/public/downloads/` 与 `Resources/Fonts/`，也拒绝开发产物、数据库、字体、密钥、环境配置等路径。命中禁项会中断导出，脚本不会静默丢掉被跟踪的文件。[.gitignore](../../.gitignore) 主要防止误加新文件，已跟踪内容仍需单独审查。
3. 脚本在独立仓库用固定维护者身份和来源提交时间逐个创建树和提交，前一版本成为下一版本的父节点。公开分支与版本标签建在这条历史上。`build/github/<版本>-<来源提交短号>/` 已存在时，工作树和分支、标签引用必须与重建结果一致。不要在这里编辑网站或修复 README。
4. 比较内容时记录 `git rev-parse 'HEAD^{tree}'` 和对应公开标签的树 ID。若开发 HEAD 已有发行后的文档提交，选择当次发行来源来比较。对照完整归档则使用公开标签生成的 tar，开发提交 ID 不适合作为公开归档的字节依据。

### 生成、验证和复用

在最终发行源码已提交、标签与版本计划一致后执行下列本地步骤。

```sh
./scripts/public-release.sh
python3 scripts/publish-github.py --prepare-only
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
(cd "build/release/$version" && shasum -a 256 -c SHA256SUMS)
```

[public-release.sh](../../scripts/public-release.sh) 在暂存目录从公开标签生成带版本前缀的 tar，用 `gzip -n -9` 压缩。它关闭随包字体，构建应用，执行互通检查及发行契约，再调用 [package.sh](../../scripts/package.sh)。打包脚本复制应用、创建指向“应用程序”的链接、制作只读文件系统并转成 ULMO 压缩镜像。随后验证、只读挂载、核对签名和 `wx --version`。单独运行 `package.sh` 时，已有可执行文件就会直接复用，可能包含本机字体或旧代码。

成功后将以下三件放在 `build/release/<版本>/`，整组保存。GitHub 自动提供的源码下载不承担这份自定义源码附件的校验。

```text
Everything-X.Y.Z-arm64.dmg
Everything-X.Y.Z-source.tar.gz
SHA256SUMS
```

两行校验文件列出安装盘与源码。发布工具还会计算校验文件自身的摘要。目标目录已存在时发行脚本走复验分支，避免重写已交付的字节。`--prepare-only` 重新核对两行摘要、源码解压后与公开标签的 tar 逐字节相同、DMG 只读挂载后的深度验签和发行契约。这能验证已有附件与发行输入，不能把同版本刚改过的代码自动装入旧 DMG。需要分发新代码就提升版本。

## 发布与恢复

只有任务明确包含公开发布，并已核对目标账号、仓库和版本时，才运行下面的联网命令。该命令在目标不存在时可以创建公开仓库，也可能补充主题。

```sh
python3 scripts/publish-github.py wondersus/Everything
```

[publish-github.py](../../scripts/publish-github.py) 校验 GitHub CLI 身份、公开仓库写权限和独立仓库的拉取及推送地址。`published_tip` 读取远端默认分支。远端是发行提交的祖先时可直接前进，远端已包含发行提交时保留其最新提交。双方分叉时，脚本先找公开树是否已在开发历史出现，否则用 `merge-tree` 验证合并内容恰好等于已验的发行树。通过后用两个父提交保留公开页面维护历史。未纳入的远端修改应先审阅并合入开发树。

它原子推送默认分支与公开标签并回读核对，然后创建或恢复 Release 草稿、补传缺少的附件、校对三个远端摘要。草稿通过才转为公开且标记最新。之后重新下载指定三个文件，逐个与本地对比，执行清单校验和下载盘的挂载检查。最后打印 Release 地址。分支推送和附件发布是两个阶段，分支更新并不意味着安装包已经公开。

| 中断位置 | 恢复办法 |
| --- | --- |
| 公开检出目录有本机改动 | 先另存并检查差异，保留原件，在干净环境从同一发行来源重新准备 |
| 远端分支或标签不符合预期 | 查明独立提交和已有标签的树。保留已发布标签，必要时为新内容建立新版本 |
| 草稿只收到部分文件 | 保持原始三件套不变，恢复连接或账号权限后重跑同一发布命令 |
| 同名附件摘要不同 | 停止上传，核对目标、原版备份、下载字节和来源标签。脚本不会覆盖冲突附件 |
| 已公开但下载验收失败 | 先确认公众实际拿到的文件，保留失败证据。若需撤回推荐，先把站点指回上次验证通过的整套版本，再准备修复版 |

只更新文档时，在独立的公开克隆中从最新默认分支同步已审阅文件并正常快进。保持标签、Release 和历史附件不变。把对应内容同步回开发树，避免下一次发布遗漏页面改动。

## 两套站点

**GitHub Pages** 从公开 `main` 的 `/docs` 部署。[首页](../index.html) 靠 [tour.js](../showcase/tour.js) 切换语言和展示状态，[tour.css](../showcase/tour.css) 管理布局。下载直接指向 GitHub Releases。新增中英文时把 `data-en` 放在最内层文字元素上，脚本替换文本时会覆盖该元素中的子节点。版本、安装盘地址、发行页链接和首次使用锚点要一起检查。发布新版本时留意分支已更新而 Release 仍为草稿的时间差。

**独立产品站** 的[中文版](../../site/public/index.html)和[英文版](../../site/public/en.html)分别维护，复用 [site.css](../../site/public/assets/site.css) 与 [site.js](../../site/public/assets/site.js)。每页三个下载入口指向本站的相对路径，GitHub 是备用链接。源码树只保存页面和可分发的静态资源，安装盘、校验文件与 TRAE 项目配置不随源码同步。

[prepare-site.py](../../scripts/prepare-site.py) 将源码检查和生成部署目录分开。执行第二行前先完成当前版本的三件套验证。

```sh
python3 scripts/prepare-site.py --check
python3 scripts/prepare-site.py
```

- `--check` 从 plist 读取版本，核对两页和九个资源都是预期的普通文件、每页三个下载链接、校验链接、发行页及脚本识别出的本地引用。它不需要已有 DMG，也不检查外部链接可用性、所有响应式图源或实际排版。
- 默认从 `build/release/<版本>/` 取附件。可用 `--release` 指定已验证的目录，`--out` 指向尚不存在的输出目录。脚本要求原始两行清单与两个文件名相符，只复制 DMG 和校验文件，再对已复制的 DMG 验算并复查清单。源码包仍从 GitHub 获取。
- 成功后输出 `build/site-<版本>/` 或指定目录，当前共 13 个文件。该目录本身就是站点根，直接包含两份 HTML、`assets/`、`downloads/`。不要把整个开发仓库、含本机状态的工作目录或上层 `build/` 交给托管平台。更新站点前保留上一份已验证部署目录。
- 按[独立站说明](../../site/README.md)更新原有 TRAE 项目。分别以匿名访问检查两种语言、手机和桌面宽度、演示和首次权限指南，再下载安装盘和校验文件，与已验证的发行附件比较。只有 DMG 的镜像目录若直接对完整清单运行校验会报告缺少源码，应只比较对应行，或在具备完整三件套的目录执行整份校验。

交接时分别写明源码提交、公开标签、发行页、实际验证的下载摘要、两套站点状态和未覆盖系统。只完成本地暂存时给出输出目录和缺少的发布环节，避免把生成文件误报成已经上线。
