# Everything 资源索引

## 安装与核对

每个版本单独提供 Apple Silicon 安装包、源码归档和 `SHA256SUMS`。选择同一版本的三个文件，放在同一个目录中。运行下列命令时，终端会逐项显示安装包与源码的校验结果。[GitHub Releases](https://github.com/wondersus/Everything/releases)

```sh
shasum -a 256 -c SHA256SUMS
```

项目工作区中的公开发行文件保存在 `build/release/<版本>/`。同目录的 Everything.app 供本机挂载对照和排错。使用者提供的字体可通过「字体册」安装，应用会识别 Smartisan Compact CNS，也支持 macOS 系统字体。[安装与升级](RELEASE.md) · [字体名称及字重](DESIGN.md)

## 图标与界面

| 资源 | 用途 |
| --- | --- |
| [原版橙色准星 ICNS](../Resources/AppIcon.icns) · [64 像素图](../Resources/Brand-64.png) · [绘制脚本](https://github.com/wondersus/Everything/blob/v0.21.1/scripts/draw-icon.swift) | 应用包与窗口共用 ICNS，内置 HTTP 页使用小图 |
| [浅色主窗口](images/light.png) · [深色与详情](images/dark.png) | 检查主窗口、结果表和详情的层级 |
| [窄窗口](images/compact.png) · [高级搜索](images/advanced.png) | 检查内容压缩和表单布局 |
| [搜索框字形对照](images/search-alignment.png) | 通过原生窗口截取的中文笔画与中心标线核对上下留白 |

截图使用测试资料库生成。复现方法和采样条件见[验收记录](VALIDATION.md)。材质与控件的实现细节见[液态玻璃指南](LIQUID_GLASS_GUIDE.md)。

## 性能与开发资料

| 文件 | 内容 |
| --- | --- |
| [benchmarks.json](benchmarks.json) | 查询、排序与索引的测量结果 |
| [ui-measurements.json](ui-measurements.json) | 侧栏、分栏、字形间距与对比度 |
| [search-ui-iterations.json](search-ui-iterations.json) | 五轮界面优化与交替复测的采样 |
| [开发交接](https://github.com/wondersus/Everything/blob/v0.21.1/AGENTS.md) · [维护者发行流程](https://github.com/wondersus/Everything/blob/v0.21.1/CONTRIBUTING.md) | 代码入口、测试命令和公开发布步骤 |
| [项目许可证](https://github.com/wondersus/Everything/blob/v0.21.1/LICENSE) · [上游来源](ORIGINS.md) · [第三方声明](../Resources/THIRD_PARTY_NOTICES.txt) | 项目与原版图标的 MIT 条款、引擎来源及依赖的许可文本 |

本机设计草稿位于 `design/`，可选字体原件位于 `Resources/Fonts/`。公开提交、源码归档和发行盘均使用定稿图标、合成样本和可分发文件。公开版的每个 Git 标签都可独立检出。
