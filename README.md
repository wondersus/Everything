<p align="center">
  <img src="docs/showcase/readme-icon.png" width="160" height="160" alt="">
</p>

<h1 align="center">奶找</h1>

<p align="center">
  <strong>为 Mac 设计的原生 Liquid Glass 文件搜索。</strong><br>
  打开奶找就能直接键入。沿侧栏缩小范围，选中结果后按空格预览。
</p>

<p align="center">
  <strong><a href="https://github.com/wondersus/Everything/releases/download/v1.1.6/Everything-1.1.6-arm64.dmg">下载 Mac 版 ↓</a></strong>
  · <a href="https://wondersus.github.io/Everything/?lang=zh">看界面导览 ↗</a>
  · <a href="docs/handbook/README.md">开发手册</a>
  · <a href="README.en.md">English</a>
</p>

<p align="center">安装后，中文系统显示「奶找」，英文系统显示 Everything。</p>

<p align="center">1.1.6 正式版 · Apple Silicon · macOS 12 起可用 · macOS 26 起使用 Liquid Glass</p>

<a href="https://wondersus.github.io/Everything/?lang=zh">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/showcase/hero-zh-dark.webp">
    <img src="docs/showcase/hero-zh-light.webp" width="100%" alt="奶找的原生 Mac 窗口。左侧按文件类型导航，中央胶囊搜索框下方显示文件名、位置和日期。">
  </picture>
</a>

**展开侧栏，接着看刚才那一行。** 在 macOS 14 及以上版本，按 ⌃⌘S 或点左上角的侧栏按钮，搜索框和结果表会一起滑动。选中行保持原来的高度。途中再按一次，侧栏就从当前位置折返。

[经典窗口](docs/images/classic.png) · [紧凑布局](docs/images/classic-compact.png) · [多标签窄窗](docs/images/tabs.png) · [发行说明](docs/RELEASE.md) · [验收记录](docs/VALIDATION.md#116-中英文名称与侧栏)

**只记得几个字，也能找到。** 按 ⌥⌘F 开启模糊搜索，输入 `海记` 就能找到「海岸田野笔记.md」。再按一次，用原文切回普通搜索。也能在搜索框右侧的「匹配选项」切换，在「设置 → 通用」选择启动和新标签页的默认方式。[用法与边界](docs/USER_GUIDE.md#模糊搜索)

**空格预览**　从结果列表按空格查看文件，按 ↑ ↓ 连续切换。小窗口会收紧列宽，完整时间可悬停查看。macOS 26 起仍可在「设置 → 通用」单独关闭主窗口的透明背景。

## 在一扇窗口里找文件

[▶ 看 7 秒实机演示](https://wondersus.github.io/Everything/?lang=zh#demo)　键入 `atlas`，从六条结果中选中 PDF，展开右侧文件详情。

<p>
  <a href="docs/showcase/detail-search.png"><img src="docs/showcase/detail-search.png" width="48%" alt="输入「海岸」后，玻璃搜索框下方只剩一个匹配的文件"></a>
  <a href="docs/showcase/detail-navigation.png"><img src="docs/showcase/detail-navigation.png" width="48%" alt="深色侧栏的选中状态与窗口工具栏"></a>
</p>

**打开就能搜索。** 搜索框会在窗口打开时自动接收键入。浏览完结果后，按 ⌘F 回到搜索框。用拼音输入时，第一个正在组字的字母就会让占位提示退场，候选词跟着插入点。清除文字后，提示回到原位。

**沿侧栏缩小范围。** 点「文稿」或「文件夹」，高亮会移到当前分类。搜索框右侧也有一个文件夹按钮，适合只想找目录的时候。收起侧栏，结果表就多出一段显示长路径的空间。

**在结果旁看详情。** 选中文件，点工具栏的「文件信息」，宽窗从右侧滑出详情，窄窗改用弹层。按空格快速查看，再用 ⌘R 在访达中定位。开启系统「减少动态效果」或「降低透明度」时，窗口会相应调整。[浅色、深色与控件特写](https://wondersus.github.io/Everything/?lang=zh) · [界面实现与验收](docs/LIQUID_GLASS_GUIDE.md)

## 可以直接输入的搜索

| 你记得什么 | 输入什么 |
| --- | --- |
| 名叫 Coding 的文件夹 | `folder: exact:Coding` |
| 桌面项目里的一段路径 | `desktop/coding/taoan` |
| 「图片」及子目录中的相机原片 | `infolder:"~/Pictures" ext:heic;dng` |
| 一批以 Report-01 开头的 PDF | `Report-01*.pdf` |
| 过去一周改过的 Markdown 文件 | `ext:md dm:pastweek` |

新配置默认按相关性排序。索引保存在本机，文件移动或改名后会跟踪更新。常用查询可以保存为书签。在 M2 Pro 上用 1.1.4 候选版搜索 108,561 项合成数据，从键入到显示首屏结果的耗时中位数为 **34.4 ms**（输入延迟为 0 ms，20 个样本）。[更多搜索示例](docs/EXAMPLES.md) · [性能实测与复现](docs/VALIDATION.md#114-连续操作和索引安全)

## 装到你的 Mac

1. 打开 `Everything-1.1.6-arm64.dmg`，将应用拖入「应用程序」。升级时先退出旧版，选择替换即可。磁盘上的文件名仍是 `Everything.app`，无需改名。公开版采用 ad-hoc 签名，尚未经 Apple 公证。[发行附件与 SHA-256](https://github.com/wondersus/Everything/releases/tag/v1.1.6) · [首次打开与升级](docs/RELEASE.md#安装字体和升级)
2. 首次打开时，按引导开启「完全磁盘访问权限」并重新打开应用，或选「稍后」直接搜索。可随时从「帮助 → 完全磁盘访问指南…」回到说明。桌面、文稿、下载、影片、音乐、图片可逐一授权。应用程序按名称可搜，应用包内部不参与索引。[搜索范围与隐私](docs/USER_GUIDE.md#本地文件和隐私)
3. **macOS 26 及以上**显示系统 Liquid Glass。**macOS 14–15** 使用标准系统材质。**macOS 12–13** 使用 AppKit 经典窗口，点底部「搜索范围」可单独授权文件夹。公开版可识别已安装的 Smartisan Compact CNS，其余情况使用系统字体。

## 用 AI 接着开发

**[打开开发手册](docs/handbook/README.md)**　跟着一条 `desktop/coding/taoan` 查询，从十行离线清单走到名称索引、相关性排序和窗口里的真实选区。七章按问题拆开，每章都链接实现与复测方法。

| 想从哪里开始 | 可直接使用的资料 |
| --- | --- |
| 查漏搜、改排序或写新语法 | [索引与恢复](docs/handbook/INDEX.md) · [搜索算法](docs/handbook/SEARCH.md) · [示例 EFU](docs/handbook/example.efu) |
| 改原生窗口或接入命令行 | [原生界面](docs/handbook/MAC_APP.md) · [文件操作](docs/handbook/WORKFLOWS.md) · [跨语言接口](docs/handbook/BRIDGE.md) |
| 复核一次优化 | [性能实录与实验命令](docs/handbook/PERFORMANCE.md) · [历史测量](docs/handbook/data/1.0.5.json) · [双版本对照脚本](Tests/benchmark_replay.py) |
| 交给 AI 或准备发行 | [20 条任务路线](docs/handbook/routes.json) · [交付与恢复](docs/handbook/DISTRIBUTION.md) · [独立官网源码](site/README.md) |

[下载主分支源码与开发资料 ZIP](https://github.com/wondersus/Everything/archive/refs/heads/main.zip)　发行标签保存当时的原始源码。上面的手册与复现实验随主分支持续维护。

把需求和指南里的起步提示词交给 AI。指南从干净检出和隔离数据开始，带它找到对应源码、跑真实窗口，再提交可复验的改动。[AI 开发指南](docs/AGENT_GUIDE.md) · [仓库级 Agent 指令](AGENTS.md)

<details>
<summary><strong>命令行、离线 EFU 与源码构建</strong></summary>

奶找运行时，可以用随包的命令行查询同一个活动索引。

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

Windows Everything 导出的 EFU 可离线查询。该项目是独立的 macOS 实现，语法、协议与文件系统的具体差异按项记录。[使用手册](docs/USER_GUIDE.md) · [兼容性清单](docs/COMPATIBILITY.md) · [项目来源](docs/ORIGINS.md)

源码构建需要 Apple Silicon Mac 和 macOS 27 SDK。

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open build/Everything.app
```

在已登录的图形会话中运行 `./scripts/verify.sh`，可覆盖引擎、授权和原生窗口。[参与开发](CONTRIBUTING.md)

</details>

[反馈问题](https://github.com/wondersus/Everything/issues/new/choose) · [MIT 许可证](LICENSE) · [第三方声明](Resources/THIRD_PARTY_NOTICES.txt)
