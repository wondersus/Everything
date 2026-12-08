<p align="center">
  <img src="Resources/Brand-64.png" width="64" height="64" alt="Everything 橙色准星图标">
</p>
<h1 align="center">Everything</h1>
<p align="center"><strong>在 Apple Silicon Mac 上快速定位本地文件与文件夹</strong></p>
<p align="center">
  <a href="https://github.com/wondersus/Everything/releases/download/v0.21.10/Everything-0.21.10-arm64.dmg"><strong>下载 0.21.10 DMG</strong></a>
  · <a href="#快速上手">快速上手</a>
  · <a href="#搜索示例">搜索示例</a>
  · <a href="README.en.md">English</a>
</p>
<p align="center">约 4 MiB · Apple Silicon · macOS 12 或更新版本 · MIT 开源</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" alt="Everything 的原生搜索窗口，左侧为文件类型，结果表显示名称、路径、大小与修改日期" width="1080">
  </picture>
</p>

忘了文件放在哪，输入名称的一部分就能缩小范围。Everything 默认把更相关的文件名和同名文件夹排在前面。选中结果，按空格预览，或用 ⌘R 直接跳到访达中的位置。

**0.21.10** 加快了结合类型的精确名称搜索，减少了打开已有索引时的工作。耗时较长的搜索会显示简短的进行中提示。[查看版本说明](docs/RELEASE.md)

## 快速上手

1. 从最新发行版下载 `Everything-<版本>-arm64.dmg`。打开磁盘映像，把 Everything 拖入「应用程序」。[下载最新版](https://github.com/wondersus/Everything/releases/latest)
2. 打开 Everything，等初始索引就绪后输入文件名。想只找目录时，点搜索框旁的文件夹按钮。
3. 如需搜索桌面、文稿或下载，在「设置 → 隐私」授权相应目录。macOS 12 和 13 的入口是窗口底部「搜索范围…」。[权限与升级步骤](docs/USER_GUIDE.md)

发行版采用 ad-hoc 签名。SHA-256 校验、初次启动和旧版升级步骤见[安装与发行说明](docs/RELEASE.md)。

## 搜索示例

| 想找什么 | 粘贴到搜索框 |
| --- | --- |
| 名称恰好为 Coding 的文件夹 | `folder: exact:Coding` |
| 项目目录及其子目录中的图片 | `infolder:"~/Documents/Projects" pic:` |
| 最近一周改过的 PDF 或 Pages 文稿 | `ext:pdf;pages dm:pastweek` |
| 名称里含「海岸」的 Markdown | `海岸 ext:md` |
| 正文含「会议纪要」的文本 | `ext:md;txt content:会议纪要` |
| 内容相同的普通文件 | `file: dupe:sha256` |

也可以在终端从运行中的应用取得 JSON。图形界面和随包的 `wx` 共用 Rust 搜索引擎。[更多查询与脚本示例](docs/EXAMPLES.md)

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

## 从结果直接工作

- **查找与整理。** 把文件类型、日期和路径条件组合起来。用搜索标签页保留不同查询，或把常用的查询和范围存成书签。点击列标题可按名称、路径、大小或日期排列全部结果。
- **预览与操作。** 原生表格支持键盘导航、多选和调整列宽。在结果中打开文件、复制路径、拖入访达或预览批量重命名。
- **保持索引可用。** 文件创建、改名、移动或删除时，索引会更新。启动时可以复用已保存的快照。
- **带走搜索结果。** 打开来自 Windows Everything 的 EFU 清单，或导出 EFU、CSV、JSON、纯文本及播放列表。需要从另一台设备查询时，可手动启用 HTTP 或 ETP。[使用手册](docs/USER_GUIDE.md)

<details>
<summary>查看窄窗口、高级搜索和常用快捷键</summary>

<p align="center">
  <img src="docs/images/compact.png" alt="窄窗口中的搜索和结果区" width="480">
  <img src="docs/images/advanced.png" alt="可组合路径、日期、大小与正文条件的高级搜索表单" width="480">
</p>

| 快捷键 | 操作 |
| --- | --- |
| ⌘F | 聚焦搜索框 |
| ↓ | 从搜索框进入结果 |
| 空格 | 快速查看所选文件 |
| ⌘R | 在访达显示所选项 |
| ⌥⌘I | 展开或收起文件信息 |
| ⇧⌘F | 打开高级搜索 |

</details>

## 0.21.10 性能实测

| 查询 | 命中数 | 0.21.9 p95 | 0.21.10 p95 |
| --- | ---: | ---: | ---: |
| `folder: exact:Coding` | 72 | 0.922 ms | **0.030 ms** |
| `file: exact:Coding` | 24 | 1.232 ms | **0.024 ms** |
| `海岸`（按相关性排序） | 73,800 | 3.823 ms | **3.487 ms** |

上表是 M2 Pro、macOS 27.2.1 上同一份 148,465 项合成索引的引擎耗时。界面首屏另行测量。192 组本机快照和 Windows EFU 查询与排序组合逐页一致。中文及全词相关性排序的临时空间由每个命中项 16 字节降至 5 字节。[样本、界面数据与完整验证](docs/VALIDATION.md)

## 系统与权限

| 系统 | 界面 |
| --- | --- |
| macOS 26 或更新版本 | 完整工作区，使用系统液态玻璃 |
| macOS 14–15 | 完整工作区，使用系统材质 |
| macOS 12–13 | AppKit 搜索窗口，支持本地索引、查询语法和 EFU |

默认在本机建立索引和执行查询。桌面、文稿、下载可分别授权。音乐、照片图库、系统托管云路径及用户资源库受隐私规则保护。公开版能读取系统中已安装的 Smartisan Compact CNS，缺少时使用 macOS 系统字体。[搜索范围与授权](docs/USER_GUIDE.md)

Everything 是独立的 macOS 实现。Windows 查询语法、EFU、协议和各平台的行为差异分别列在兼容性清单里。[Windows 兼容性清单](docs/COMPATIBILITY.md)

## 从源码构建

准备 Apple Silicon Mac、带 macOS 27 SDK 的 Xcode 或命令行开发工具，以及首次获取 Rust 依赖的网络连接。

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open 'build/Everything.app'
```

在已登录的图形会话中运行 `./scripts/verify.sh`，可验证引擎、原生窗口、实时索引和包签名。[开发交接](AGENTS.md) · [发行流程](CONTRIBUTING.md)

[液态玻璃指南](docs/LIQUID_GLASS_GUIDE.md) · [资源索引](docs/RESOURCES.md) · [反馈问题](https://github.com/wondersus/Everything/issues/new/choose) · [MIT 许可证](LICENSE) · [第三方声明](Resources/THIRD_PARTY_NOTICES.txt)
