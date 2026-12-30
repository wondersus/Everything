# Everything 资源索引

## 安装与核对

每个版本单独提供 Apple Silicon 安装包、源码归档和 `SHA256SUMS`。选择同一版本的三个文件，放在同一个目录中。运行下列命令时，终端会逐项显示安装包与源码的校验结果。[GitHub Releases](https://github.com/wondersus/Everything/releases)

```sh
shasum -a 256 -c SHA256SUMS
```

项目工作区在 `build/release/<版本>/` 保存已验证的 DMG、源码归档和校验文件。通过只读挂载 DMG 可以检查随包应用。应用识别通过「字体册」安装的 Smartisan Compact CNS，并支持 macOS 系统字体。[安装与升级](RELEASE.md) · [字体名称及字重](DESIGN.md)

## 图标与界面

| 资源 | 用途 |
| --- | --- |
| [白瓷底系统图标](../Resources/AppIcon.icns) · [透明角色图](../Resources/Brand-64.png) · [构建步骤](DESIGN.md#角色图标) | 系统读取 ICNS，侧栏、经典窗口和 HTTP 页共用透明角色 |
| [浅色主窗口](images/light.png) · [深色与详情](images/dark.png) | 检查主窗口、结果表和详情的层级 |
| [经典窗口](images/classic.png) · [经典窄窗](images/classic-compact.png) | 1.1.4 在 macOS 27.3 实际运行 AppKit 兼容分支，使用合成文件 |
| [窄窗口](images/compact.png) · [多标签窄窗](images/tabs.png) · [高级搜索](images/advanced.png) | 检查内容压缩、当前标签和表单布局 |
| [搜索框字形对照](images/search-alignment.png) | 通过原生窗口截取的中文笔画与中心标线核对上下留白 |

自 1.1.1 起，安装包内置使用手册、示例、来源与设计说明、许可证和第三方声明。开发手册、基准数据和截图可在对应版本的源码归档中找到。

浅色、深色与窄窗口基础示例取自 1.0.1（构建 47）。经典窗口、经典窄窗和多标签窄窗取自 1.1.4（构建 60）。复现时，先用 `Tests/make_fixture.py <目录> --visual` 生成样本并为其建立独立索引，再启动 `Everything --index <索引> --ui-check <输出目录>`。早期手册图片等比缩放至 1120 像素宽，近期实窗保留原生像素，均以无损 PNG 保存。搜索框字形对照图保留对应验收时的测量标线。[验收记录](VALIDATION.md) · [液态玻璃指南](LIQUID_GLASS_GUIDE.md)

## GitHub 界面导览

中文版首页和界面导览使用 1.1.6 的真实窗口与合成文件。浅色取自 light.png，深色取自 folder-filter-documents.png。GitHub 展示图宽 1900 像素，独立站按屏幕宽度选择 800 或 1520 像素的 WebP。英文展示沿用 1.0.1 的原生窗口与原创背景。[界面导览](https://wondersus.github.io/Everything/)

演示沿用独立测试窗口的实机录屏，输入 `atlas` 后从六条结果中选中 PDF，再展开、收起文件信息。左上角品牌区域使用 1.0.1 同位置的实窗像素更新，逐帧核对图标。视频为 6.67 秒 H.264，无音轨，封面取自更新后的影片。

| 资源 | 用途 |
| --- | --- |
| [仓库首页图标](showcase/readme-icon.png) | 从白瓷底系统图标导出 320 × 320 的透明 PNG，中英文 README 以 160 × 160 居中展示 |
| [导览页图标](showcase/brand.png) | 96 × 96，供导览页页首和浏览器标签使用 |
| [浅色头图](showcase/hero-light.jpg) · [深色头图](showcase/hero-dark.jpg) | 1536 × 768，README 跟随读者的外观；导览页可手动切换。深色图亦用于仓库链接的分享预览 |
| [搜索框近景](showcase/detail-search.png) · [侧栏近景](showcase/detail-navigation.png) | 1016 × 458，点图可查看原尺寸 |
| [实机演示](showcase/workspace.mp4) · [录屏封面](showcase/poster.jpg) | 1440 × 910，使用原生播放器，按需播放 |
| [导览页](index.html) · [排版](showcase/tour.css) · [外观与语言切换](showcase/tour.js) | GitHub Pages 从公开 `main` 的 `/docs` 发布静态文件 |

## 性能与开发资料

| 文件 | 内容 |
| --- | --- |
| [分章手册](handbook/README.md) · [任务路线](handbook/routes.json) | 七章实现详解，按用户动作映射到源码、测试和验收条件 |
| [示例 EFU](handbook/example.efu) · [检查器](../Tests/handbook.py) | 十行 UTF-8 清单与隔离的命令行验证 |
| [优化实录](handbook/PERFORMANCE.md) · [历史样本](handbook/data/1.0.5.json) | 跨版本实测、退化场景与指标复算 |
| [逐页差分](../Tests/benchmark_replay.py) · [内存探针](../Tests/open_memory.c) | 在相同快照、EFU 和查询序列上验证两个构建 |
| [独立双语官网](../site/README.md) · [站点打包](../scripts/prepare-site.py) | 可公开的网页、样式、脚本、截图和视频，下载镜像由发行附件校验产生 |
| [benchmarks.json](benchmarks.json) | 查询、排序与索引的测量结果 |
| [ui-measurements.json](ui-measurements.json) | 侧栏、分栏、字形间距与对比度 |
| [search-ui-iterations.json](search-ui-iterations.json) | 五轮界面优化与交替复测的采样 |
| [AI 开发指南](AGENT_GUIDE.md) · [开发交接](../AGENTS.md) · [维护者发行流程](../CONTRIBUTING.md) | 代码入口、可复制的测试命令和公开发布步骤 |
| [项目许可证](../LICENSE) · [上游来源](ORIGINS.md) · [第三方声明](../Resources/THIRD_PARTY_NOTICES.txt) | 项目许可、引擎来源及依赖的许可文本 |

本机设计草稿位于 `design/`，可选字体原件位于 `Resources/Fonts/`。公开提交、源码归档和发行盘均使用定稿图标、合成样本和可分发文件。公开版的每个 Git 标签都可独立检出。
