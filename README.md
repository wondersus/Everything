# Everything

Everything 是为 macOS 27 编写的本地文件搜索应用。键入文件名即可搜索已建立的索引，选中结果后按空格快速查看，按 ⌘R 在访达中定位。本机定制界面使用 Smartisan T 黑。公开包识别已安装的同款字体，也可使用系统字体。应用采用原版橙色准星图标，搜索引擎与命令行工具随应用一起分发。

![Everything 浅色主窗口，显示设计、开发和编辑资料库中的真实搜索结果](docs/images/light.png)

## 安装与首次使用

**Everything 0.21.4** 适用于 Apple Silicon，最低要求为 macOS 27.0。应用使用 macOS 27.2 SDK 构建，在 macOS 27.2.1 上验证。下载 DMG，打开后将 Everything.app 拖入「应用程序」。发行包采用 ad-hoc 签名。[下载 Apple Silicon DMG](https://github.com/wondersus/Everything/releases/download/v0.21.4/Everything-0.21.4-arm64.dmg) · [源码与 SHA-256 校验文件](https://github.com/wondersus/Everything/releases/tag/v0.21.4)

macOS 授权后，Everything 会自动索引桌面、文稿、下载与访达可见的本地磁盘。「设置 → 隐私」显示各目录的状态和授权入口。索引范围排除音乐、照片图库、用户资源库及系统托管的云盘目录。中文输入法在搜索框显示首个拼音字符时会隐藏提示文字，选字后执行搜索。[使用手册](docs/USER_GUIDE.md)

| 想找什么 | 输入 |
| --- | --- |
| 最近一周修改过的 PDF 或 Pages 文稿 | `ext:pdf;pages dm:pastweek` |
| 名称中含有“海岸”的 Markdown 文件 | `海岸 ext:md` |
| 包含一份 README 的目录 | `folder: childfile:README.md` |
| 文本中写到“会议纪要”的文件 | `ext:md;txt content:会议纪要` |
| 当前范围内内容相同的普通文件 | `file: dupe:sha256` |

搜索框旁可以调整完整单词、大小写、路径、正则和变音符号匹配。侧栏提供类别、书签及实时索引事件。结果支持排序、多选、拖到访达、文件信息、快速查看、批量重命名预览、拷贝、移动与废纸篓。右键列标题可以修改显示列和行距。

「文件」菜单可以载入 Everything EFU 清单、从 ETP 获取远程结果、导出当前结果，并切回本机索引。网络共享需要在「设置 → 共享」中手动启动。Windows 功能分支、平台对应关系和未覆盖的行为见[兼容性清单](docs/COMPATIBILITY.md)。

## 源码构建

需要 macOS 27 SDK 对应的 Apple Command Line Tools 或 Xcode，以及可下载 Cargo 依赖的网络环境。以下命令在仓库根目录执行。

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open 'build/Everything.app'
```

构建脚本选择 `xcrun` 当前激活的 macOS 27 SDK，使用锁定的 Rust 依赖和项目内工具链。仅安装完整 Xcode 的机器也可以用 `DEVELOPER_DIR` 指定该套开发工具。打包命令是 `./scripts/package.sh`，验收入口是 `./scripts/verify.sh`。

## 使用与接手

- [使用手册](docs/USER_GUIDE.md) 涵盖搜索、索引、书签、EFU、CLI、本地 API 和远程连接。
- [兼容性清单](docs/COMPATIBILITY.md) 对照 voidtools 的 Windows 稳定版和公开的 1.5 功能。
- [工程与设计](docs/ENGINEERING.md) 记录搜索路径、文件事件、原生交互和调研来源。
- [版本与验收](docs/VALIDATION.md) 给出功能测试、可复现命令、对照条件和延迟数据。
- [AI / 开发者交接](AGENTS.md) 指明修改入口、数据所有权、回归检查和已知边界。
- [品牌与字体规范](docs/DESIGN.md) 记录真实字重、排版参数、技术大厂网页参考和图标校验值。
- [资源索引](docs/RESOURCES.md) 列出原版图标、五张界面截图、性能数据及各版发行文件的用途。
- [液态玻璃 AI 开发指南](docs/LIQUID_GLASS_GUIDE.md) 给出材质、排版、动效、键盘、屏幕采样与回归方法。
- [发行说明](docs/RELEASE.md) 和[参与开发](CONTRIBUTING.md) 涵盖安装、升级、公开构建和分发。
- [代码来源](docs/ORIGINS.md) 和 [第三方声明](Resources/THIRD_PARTY_NOTICES.txt) 随安装包分发。

源代码和项目绘制的图标使用 [MIT 许可证](LICENSE)。本项目独立开发和分发。voidtools Everything 的行为对照和 MIT 上游贡献记录在[来源说明](docs/ORIGINS.md)。
