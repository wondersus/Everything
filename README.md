<p align="center">
  <img src="Resources/Brand-64.png" width="76" height="76" alt="Everything 橙色准星图标">
</p>
<h1 align="center">Everything</h1>
<p align="center"><strong>Apple Silicon 上的本地文件与文件夹搜索</strong></p>
<p align="center">
  <a href="https://github.com/wondersus/Everything/releases/latest"><strong>下载最新版 DMG</strong></a>
  · <a href="#快速上手">快速上手</a>
  · <a href="docs/USER_GUIDE.md">使用手册</a>
  · <a href="README.en.md">English</a>
</p>
<p align="center">macOS 12 及以上 · Apple Silicon · MIT 开源</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" alt="Everything 通过原生表格显示本地文件、位置、大小和修改时间" width="1080">
  </picture>
</p>

搜索一个记不清位置的文件夹，找出某个项目里的所有 PDF，或者定位昨天改动的文稿。Everything 维护一份可更新的本地索引，让文件名、路径和搜索条件随输入一起收窄。选中结果即可在访达定位、按空格预览或复制完整路径。

## 快速上手

1. 从 [最新发行版](https://github.com/wondersus/Everything/releases/latest) 下载 Apple Silicon 安装盘，将 Everything 拖到「应用程序」。
2. 打开应用并让它建立本机索引。输入文件名的一部分，或者点搜索框旁的文件夹按钮。全局唤起快捷键在「设置 → 通用」里更改。
3. 如果要搜索桌面、文稿或下载，在「设置 → 隐私」授权对应目录。已有索引可在补入文件夹期间继续查询。

| 键盘 | 操作 |
| --- | --- |
| ⌘F | 聚焦搜索框 |
| ↓ | 从搜索框进入结果 |
| ⌘R | 在访达显示选中项 |
| 空格 | 快速查看选中的文件 |
| ⌥⌘I | 展开或收起文件信息 |
| ⇧⌘F | 打开高级搜索 |

发行版采用 ad-hoc 签名。核验安装盘、更新旧版本与调整权限的步骤见[安装与发行说明](docs/RELEASE.md)。

## 为什么用 Everything

**先找到文件夹，再继续工作。** 输入完整名称优先显示同名文件夹。关键词较多时可切换到相关性排序，完整名称、连续词组和文件名内命中的结果会优先出现。结果也能按路径、大小或日期排序。

**把一个长查询分成几步。** 先选择「图像」「源代码」或「文件夹」，再限定位置、时间和扩展名。高级搜索可以组合条件，常用的搜索范围与表达式可一并保存为书签。

**文件工具就在结果里。** 原生 AppKit 表格支持多选、拖到访达、调整列宽和紧凑行距。文件信息、Quick Look、复制路径与批量重命名预览都从当前结果进入。侧栏和工具栏随系统外观变化，macOS 26 起使用系统液态玻璃。

**在本机维护索引。** Everything 持续处理创建、删除、移动和改名，并保存可重用的索引快照。普通文件可按需查正文，重复项可按名称、大小或 SHA-256 查找。在 108,561 项样本上，新版 128 行分页响应的 p95 由 247 µs 降至 72 µs。[测量范围与复现](docs/VALIDATION.md)

**同一套搜索可用于脚本。** 随应用分发的 `wx` 与图形界面共用 Rust 引擎。可以查询活动索引，也可以搜索离线 Everything EFU 清单。导出支持 EFU、CSV、JSON、纯文本与播放列表。HTTP 和 ETP 共享在设置中手动开启。[命令行与共享](docs/USER_GUIDE.md)

## 把想找的东西写进搜索框

| 要找什么 | 输入 |
| --- | --- |
| 精确匹配名称为 Coding 的文件夹 | `folder: exact:Coding` |
| 项目目录和子目录里的图片 | `infolder:"~/Documents/Projects" pic:` |
| 最近一周修改过的 PDF 或 Pages 文件 | `ext:pdf;pages dm:pastweek` |
| 名称里出现海岸的 Markdown | `海岸 ext:md` |
| 正文里出现会议纪要的文本 | `ext:md;txt content:会议纪要` |
| 在普通文件中查找相同内容 | `file: dupe:sha256` |
| 路径上的指定父子目录 | `desktop/Projects/Design` |

[更多查询范例与使用提示](docs/EXAMPLES.md)

终端里可以查询正在运行的应用并取得 JSON：

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

<details>
<summary>查看窄窗口和高级搜索</summary>

<p align="center">
  <img src="docs/images/compact.png" alt="窄窗口中的搜索和结果区" width="480">
  <img src="docs/images/advanced.png" alt="可组合路径、日期、大小与正文条件的高级搜索表单" width="480">
</p>
</details>

## 系统、权限与现有工作流

| 系统 | 界面 |
| --- | --- |
| macOS 26 及以上 | 原生完整工作区与系统液态玻璃 |
| macOS 14–15 | 使用系统材质的完整 SwiftUI / AppKit 工作区 |
| macOS 12–13 | AppKit 搜索窗口，支持相同的搜索引擎、索引和 EFU |

Everything 面向 Apple Silicon。公开发行包含 macOS 原生字体回退，并识别用户已安装的 Smartisan Compact CNS 字体。本机构建可随包使用已有的 Smartisan T 黑。

桌面、文稿和下载按所选目录单独授权。音乐、照片图库、系统云同步目录及用户资源库按隐私策略排除。索引和搜索默认在本机完成。想把索引给其他设备查询时，可明确选择 HTTP 或 ETP 的监听地址和下载范围。[索引、隐私与共享说明](docs/USER_GUIDE.md)

本项目是独立的 macOS 实现。来自 Windows Everything 的用户可带来 EFU 文件清单并使用熟悉的表达式。平台映射、对照方法和仍待验证的功能在兼容性清单中逐项维护。[Windows 兼容性清单](docs/COMPATIBILITY.md)

## 从源码构建

需要 Apple Silicon Mac、带 macOS 27 SDK 的 Xcode 或命令行开发工具，以及首次获取 Rust 依赖的网络连接。

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open 'build/Everything.app'
```

在已登录的图形会话中运行 `./scripts/verify.sh` 可以核对引擎、原生窗口、兼容窗口、实时索引和包签名。构建与实验输出集中在 `build/`。

| 想了解 | 从这里开始 |
| --- | --- |
| 查询、文件操作和索引范围 | [使用手册](docs/USER_GUIDE.md) |
| 性能数字、样本与复现 | [版本与验收](docs/VALIDATION.md) |
| 窗口、材质和中文输入的设计 | [液态玻璃指南](docs/LIQUID_GLASS_GUIDE.md) |
| 代码入口、构建与发行 | [开发交接](AGENTS.md) · [参与开发](CONTRIBUTING.md) |
| 图标、字体、依赖与代码来源 | [资源索引](docs/RESOURCES.md) · [代码来源](docs/ORIGINS.md) |

遇到问题时，欢迎提交能复现的查询、系统版本和应用版本。[报告问题或建议](https://github.com/wondersus/Everything/issues/new/choose) · [MIT 许可证](LICENSE) · [第三方声明](Resources/THIRD_PARTY_NOTICES.txt)
