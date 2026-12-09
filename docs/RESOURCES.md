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
| [橙色准星 ICNS](../Resources/AppIcon.icns) · [64 像素图](../Resources/Brand-64.png) · [绘制脚本](../scripts/draw-icon.swift) · [无损压缩脚本](../scripts/compact-icon.py) | 系统读取 ICNS，侧栏和 HTTP 页共用同源的透明小图 |
| [浅色主窗口](images/light.png) · [深色与详情](images/dark.png) | 检查主窗口、结果表和详情的层级 |
| [窄窗口](images/compact.png) · [高级搜索](images/advanced.png) | 检查内容压缩和表单布局 |
| [搜索框字形对照](images/search-alignment.png) | 通过原生窗口截取的中文笔画与中心标线核对上下留白 |

随包手册的四张截图取自 0.21.16（构建 44）公开版的原生窗口。复现时，先用 `Tests/make_fixture.py <目录> --visual` 生成样本并为其建立独立索引，再启动 `Everything --index <索引> --ui-check <输出目录>`。手册图片统一缩放至 1120 像素宽，以 PNG 保存。四图无损压缩后合计 946,269 字节，逐像素核对 RGBA，并验证透明度、颜色配置和所有非 IDAT 数据块。搜索框字形对照图单独保留原验收时的测量标线。[验收记录](VALIDATION.md) · [液态玻璃指南](LIQUID_GLASS_GUIDE.md)

## GitHub 界面导览

仓库首页和[界面导览](https://wondersus.github.io/Everything/)使用 0.21.16 公开版的真实窗口与合成文件。浅色、深色头图把窗口置于原创背景上，控件特写直接裁自实窗。演示只捕获独立测试窗口，输入 `atlas` 后从六条结果中选中 PDF，再展开、收起文件信息。视频为 6.67 秒 H.264，无音轨，封面来自同一段录屏。展示资源只用于仓库和 GitHub Pages。

| 资源 | 用途 |
| --- | --- |
| [浅色头图](showcase/hero-light.jpg) · [深色头图](showcase/hero-dark.jpg) | 1536 × 768，README 跟随读者的外观；导览页可手动切换。深色图亦用于仓库链接的分享预览 |
| [搜索框近景](showcase/detail-search.png) · [侧栏近景](showcase/detail-navigation.png) | 1016 × 458，点图可查看原尺寸 |
| [实机演示](showcase/workspace.mp4) · [录屏封面](showcase/poster.jpg) | 1440 × 910，使用原生播放器，按需播放 |
| [导览页](index.html) · [排版](showcase/tour.css) · [外观与语言切换](showcase/tour.js) | GitHub Pages 从公开 `main` 的 `/docs` 发布静态文件 |

## 性能与开发资料

| 文件 | 内容 |
| --- | --- |
| [benchmarks.json](benchmarks.json) | 查询、排序与索引的测量结果 |
| [ui-measurements.json](ui-measurements.json) | 侧栏、分栏、字形间距与对比度 |
| [search-ui-iterations.json](search-ui-iterations.json) | 五轮界面优化与交替复测的采样 |
| [AI 开发指南](AGENT_GUIDE.md) · [开发交接](../AGENTS.md) · [维护者发行流程](../CONTRIBUTING.md) | 代码入口、可复制的测试命令和公开发布步骤 |
| [项目许可证](../LICENSE) · [上游来源](ORIGINS.md) · [第三方声明](../Resources/THIRD_PARTY_NOTICES.txt) | 项目与原版图标的 MIT 条款、引擎来源及依赖的许可文本 |

本机设计草稿位于 `design/`，可选字体原件位于 `Resources/Fonts/`。公开提交、源码归档和发行盘均使用定稿图标、合成样本和可分发文件。公开版的每个 Git 标签都可独立检出。
