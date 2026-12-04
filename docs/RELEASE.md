# Everything 0.16.0

Everything 是面向 macOS 27 的独立本地文件搜索工具，使用 SwiftUI、AppKit 与 Rust。此版本适用于 Apple Silicon，最低系统版本为 macOS 27.0，构建使用 macOS 27.2 SDK。

## 这一版的变化

- 访达、Dock、窗口、关于面板、命令行说明和共享页面统一使用 Everything。恢复原版橙色准星图标。旧配置空闲时，应用整体迁移已有索引、书签、偏好及文件事件游标。
- 搜索图标、原生文本编辑器和清除按钮占用独立区域。焦点、选中文字、长查询、深浅外观和中文输入法使用同一编辑器。
- 侧栏选区由一块可中断的 Core Animation 图层驱动，实时文件表根据行数变化的规模更新。文件信息按可用宽度切换位置，远程获取可以取消。
- 新增真实窗口的几何、截图对比度、连续侧栏点击和分栏展开收起检查。开发者可以从液态玻璃指南、验收数据和贡献说明复现。

## 安装、字体和升级

下载 Apple Silicon DMG，将 Everything.app 拖入应用程序，再打开。应用包使用本机 ad-hoc 签名。公开构建读取系统已有的 Smartisan Compact CNS，未安装时使用 macOS 系统字体。本机定制构建可以打包使用者自己提供的字体。两种构建使用相同的包名与版本。

原配置目录空闲时会迁移至 `~/Library/Application Support/local.everything.finder`。运行旧实例时先正常退出以保存索引。使用独立配置时，`--profile` 和 `EVERYTHING_PROFILE` 均可指定位置。macOS 可能要求为新包标识重新授予完全磁盘访问或重新启用登录启动。服务端用户名为 `everything`。

下载同一版本的源码、DMG 与 SHA256SUMS，在下载目录运行 `shasum -a 256 -c SHA256SUMS`。源代码和依赖声明随公开仓库分发，Windows 对照范围见兼容性清单。[功能差异](COMPATIBILITY.md) · [使用手册](USER_GUIDE.md) · [界面验收](VALIDATION.md)
