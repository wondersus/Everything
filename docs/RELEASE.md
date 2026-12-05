# Everything 0.21.0

Everything 是面向 macOS 27 的独立本地文件搜索工具，使用 SwiftUI、AppKit 与 Rust。此版本适用于 Apple Silicon，最低系统版本为 macOS 27.0，构建使用 macOS 27.2 SDK。

## 这一版的变化

- 修正搜索提示偏高，以及带字的搜索框在焦点移到结果表时上跳。搜索、索引动态、窄窗长表达式与高对比度模式均加入真实窗口的字形验收。
- 从非活动窗口第一次点胶囊留白或文字区即可取得输入焦点。⌘F、Esc、方向键和输入法根据当前编辑器处理，搜索框对辅助功能提供单一提示。焦点描边跟随系统对比度与减少动态设置。
- 文件表在后台准备 1× 和 2× 的访达图标。离线清单使用文件类型图标。快速滚动时按可见范围请求结果页，缓存优先保留当前视口，避免迟到的旧页面挤出正在阅读的文件名。
- 侧栏选区对齐屏幕像素，切换减少动态效果时可立即停住。版本间的测试条件、指标及截图见[界面验收](VALIDATION.md)。

## 安装、字体和升级

下载 Apple Silicon DMG，将 Everything.app 拖入应用程序，再打开。应用包使用本机 ad-hoc 签名。公开构建读取系统已有的 Smartisan Compact CNS，未安装时使用 macOS 系统字体。本机定制构建可以打包使用者自己提供的字体。两种构建使用相同的包名与版本。

原配置目录空闲时会迁移至 `~/Library/Application Support/local.everything.finder`。运行旧实例时先正常退出以保存索引。使用独立配置时，`--profile` 和 `EVERYTHING_PROFILE` 均可指定位置。macOS 可能要求为新包标识重新授予完全磁盘访问或重新启用登录启动。服务端用户名为 `everything`。

下载同一版本的源码、DMG 与 SHA256SUMS，在下载目录运行 `shasum -a 256 -c SHA256SUMS`。源代码和依赖声明随公开仓库分发，Windows 对照范围见兼容性清单。[功能差异](COMPATIBILITY.md) · [使用手册](USER_GUIDE.md) · [界面验收](VALIDATION.md)
