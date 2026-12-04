# 源码来源与许可证

Everything 是一个独立构建的 macOS 文件搜索项目。原生索引、C 桥接、虚拟结果表、文件操作和部分 Swift 状态管理源自 EverythingMac 提交 `a362383750a3158478572eeae596c01a2e30690a`。该项目的索引源自 Cardinal。代码使用 MIT 许可证，版权声明随源代码和应用一同提供。 [EverythingMac 固定版本](https://github.com/seedds/EverythingMac/tree/a362383750a3158478572eeae596c01a2e30690a) · [Cardinal](https://github.com/cardisoft/cardinal)

voidtools Everything 的官方文档用于界定行为兼容目标。Everything 使用自己的工程、包标识、图标、设置和索引目录。 [voidtools](https://www.voidtools.com/)

Cargo.lock 固定 Rust 依赖版本。Swift 桌面层使用 macOS 系统框架。

本机定制字体由使用者提供。公开源码、公开 DMG 和公开仓库均排除字体文件与早期设计素材。公开版可以读取系统中已经安装的 Smartisan Compact CNS。当前橙色准星图标由项目的 scripts/draw-icon.swift 绘制，随项目分发。字体的名称和出处见[设计资料](DESIGN.md)。

未随部分 Cargo 发布包提供的 objc2 系列许可文件取自其 .cargo_vcs_info.json 记录的上游提交。typed-num 的清单指定 WTFPL，随包附对应的 SPDX 标准许可文本。可用 scripts/notices.py 根据锁定的 Darwin 构建依赖重新生成 THIRD_PARTY_NOTICES.txt。
