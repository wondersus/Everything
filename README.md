<p align="center"><img src="Resources/Brand-64.png" width="64" height="64" alt=""></p>
<h1 align="center">Everything</h1>
<p align="center">按文件名、文件夹名或一段路径，找回 Mac 上的文件。</p>
<p align="center">
  <strong><a href="https://github.com/wondersus/Everything/releases/download/v0.21.16/Everything-0.21.16-arm64.dmg">下载 0.21.16 · Apple Silicon</a></strong>
  &nbsp;·&nbsp; <a href="https://github.com/wondersus/Everything/releases/latest">发行说明与校验文件</a>
  &nbsp;·&nbsp; <a href="README.en.md">English</a>
</p>
<p align="center">macOS 12 及以上 · 简体中文界面 · MIT 开源</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" width="960" alt="Everything 搜索工作区，左侧选择文件类型，右侧按名称、位置、大小和日期浏览结果">
  </picture>
</p>

输入 `coding`，名为 `Coding` 的文件夹会优先显示。只记得一段路径？输入 `desktop/Projects/Design` 也能逐层查找。按 ↓ 进入结果，空格预览，⌘R 在访达中定位。文件移动或改名后，本地索引会跟踪变化，重新打开应用可接着使用已有索引。

[安装与授权](#安装与授权) · [搜索示例](#搜索示例) · [0.21.16 性能实测](#性能实测) · [命令行与离线清单](#命令行与离线清单) · [从源码构建](#从源码构建)

## 安装与授权

1. 打开下载的 DMG，把 **Everything** 拖入「应用程序」，再从那里启动。首次建库完成后，输入一个熟悉的文件名即可搜索。发行页同时提供源码和 SHA-256 清单，公开构建采用 ad-hoc 签名，尚未取得 Apple 公证。[安装与校验说明](docs/RELEASE.md)
2. **只想搜桌面？** 在「设置 → 隐私」点「授权桌面…」。文稿和下载也可分别授权。macOS 12–13 的入口在窗口底部「搜索范围…」。
3. **需要更多本地磁盘？** 从权限提示进入系统设置，为「应用程序」里的 Everything 打开「完全磁盘访问权限」，再重新启动应用。也可以选「稍后」继续搜索。工作区左上角名称右侧的感叹号可再次打开说明。经典窗口的入口在应用图标旁。[搜索范围与升级后的权限](docs/USER_GUIDE.md#本地文件和隐私)

普通项目里的图片、音频和视频都能按名称搜索。索引会跳过音乐、图片、影片等个人媒体目录、照片图库、用户资源库，以及 iCloud 和文件提供商托管的路径。正文和 SHA-256 摘要在查询需要时读取。[隐私与索引行为](docs/USER_GUIDE.md#本地文件和隐私)

## 搜索示例

| 如果你记得… | 粘贴到搜索框 |
| --- | --- |
| 文件夹全名是 Coding | `folder: exact:Coding` |
| 报告文件名以 Report-01 开头，以 .pdf 结尾 | `Report-01*.pdf` |
| PDF 就在「下载」的第一层 | `parent:"~/Downloads" ext:pdf` |
| 项目说明在过去一周改过 | `design ext:md;pdf dm:pastweek` |
| 图片在 Projects 目录的某一层 | `infolder:"~/Documents/Projects" pic:` |
| 文本正文中写了「会议纪要」 | `ext:md;txt content:"会议纪要"` |
| 想找内容相同的视频 | `ext:mov;mp4 file: dupe:sha256` |

默认按相关性排列。点列标题可按大小或修改日期重排。选中多项可以复制路径、拖到访达或预览批量改名。经常用的条件可保存为书签，或按 ⌘T 开一个新标签保留当前查询。⇧⌘F 打开高级搜索表单，⌘/ 查看带可运行示例的帮助。[更多可复制查询](docs/EXAMPLES.md)

<details>
<summary>查看高级搜索表单和窄窗口</summary>

<p align="center"><img src="docs/images/advanced.png" width="640" alt="高级搜索表单，可组合关键词、目录、类型、日期等条件"></p>
<p align="center"><img src="docs/images/compact.png" width="480" alt="窄窗口中保留搜索框和结果表"></p>

</details>

## 性能实测

| 实际操作 | 版本对照 | 旧版 → 新版 |
| --- | --- | ---: |
| 查找以指定前缀开头的名称，`startwith:source-099` | 0.21.15 → 0.21.16 | 11.437 → **0.082 ms**，引擎 p95 |
| 用通配符查找一批报告，`Report-01*.pdf` | 0.21.15 → 0.21.16 | 1.905 → **0.233 ms**，引擎 p95 |
| 一批 4,096 条创建事件和 4,096 个不同已索引文件的属性变更，在索引锁内生成更新计划 | 0.21.15 → 0.21.16 | 1,380.271 → **6.289 ms**，5 轮中位数 |
| 普通键入到结果首屏绘制，10 万文件，输入延迟设为 0 ms | 0.21.15 → 0.21.16 | 56.21 → **50.99 ms**，实窗中位数 |
| 在 148,465 项索引中查找 `folder: exact:Coding`，命中 72 项 | 0.21.9 → 0.21.10 | 0.922 → **0.030 ms**，引擎 p95 |
| 在 8,192 项 EFU 清单中，通过本地接口取回 4,096 条 JSON 结果 | 0.21.12 → 0.21.13 | 115.39 → **2.64 ms**，往返中位数 |
| 启动后在两扇窗口间切回主窗口 133 次 | 0.21.14 → 0.21.15 | 134 → **1 次**权限检查 |

0.21.16 的前缀测试使用 M2 Pro、160,000 个合成文件和 36 个目录，4 个查询线程，预热后交替测量 40 次。窄前缀 `source-099` 的引擎 p95 提速约 139 倍，较宽的 `IMG*` 从 2.564 降至 2.023 ms。p95 表示 95% 的采样在该时间内完成。[前缀查询复现脚本](Tests/benchmark_prefix.py)

批量变更的 219 倍收益对应持锁生成更新计划的时间。本地接口的往返计时包括传输整页回复。验收记录另列了键入到首屏的延迟、内存占用和各项样本构成。[性能与验收记录](docs/VALIDATION.md)

## 命令行与离线清单

应用包自带 `wx`。保持 Everything 运行，下列命令会从活动索引返回最多 10 条 JSON 结果。

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

从 Windows Everything 导出的 EFU 可以直接打开，原磁盘断开时仍可按名称和路径查询。结果可以导出成 EFU、CSV、JSON、文本或播放列表。需要在另一台设备查询时，可手动启用 HTTP 或 ETP 服务。[命令行、导出与共享](docs/USER_GUIDE.md)

## 系统与兼容性

| Apple Silicon Mac | 可用界面 |
| --- | --- |
| macOS 26 及以上 | 完整工作区，使用系统 Liquid Glass |
| macOS 14–15 | 完整工作区，使用系统材质 |
| macOS 12–13 | AppKit 经典窗口，本地索引、路径搜索、相关性排序、EFU 与访达定位 |

这是独立开发的 macOS 实现。Windows Everything 用户可按功能核对语法、清单、协议和文件系统差异。公开版可使用本机已安装的 Smartisan Compact CNS 字体，其余情况下使用系统字体。[Windows 兼容性清单](docs/COMPATIBILITY.md) · [项目来源](docs/ORIGINS.md)

## 从源码构建

在 Apple Silicon Mac 上准备 macOS 27 SDK，首次构建需联网获取 Rust 工具链和依赖。

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open build/Everything.app
```

在已登录的图形会话中运行 `./scripts/verify.sh`，可验证搜索引擎、权限范围、原生窗口和安装包身份。[开发交接](AGENTS.md) · [贡献与发行](CONTRIBUTING.md) · [原生界面设计指南](docs/LIQUID_GLASS_GUIDE.md)

[反馈问题](https://github.com/wondersus/Everything/issues/new/choose) · [MIT 许可证](LICENSE) · [第三方声明](Resources/THIRD_PARTY_NOTICES.txt)
