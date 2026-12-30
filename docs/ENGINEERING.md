# 工程与设计

## 依据与取舍

官方资料说明 Everything 对 NTFS 使用卷索引和变更日志，对其他来源可建立文件夹索引。文件名、路径和元数据构成普通搜索，内容操作需要访问文件。公开资料并未披露实际的全部数据结构和闭源实现细节。Everything 对照公开的操作语义，采用独立的 Mac 文件枚举、事件流和名称索引。[Everything 索引](https://www.voidtools.com/support/everything/indexes/) · [搜索函数](https://www.voidtools.com/support/everything/searching/) · [Apple FSEvents](https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html)

调研了 Cardinal 的常驻 Rust 索引、EverythingMac 的 C/Swift 桥接和大结果表，以及 Oil Find 的文件名存储与连续搜索思路。选定固定版本的 EverythingMac 作为获 MIT 授权的引擎起点，保留 Cardinal 的版权说明。Everything 新增的查询、清单、协议、界面和分发脚本都在此仓库内，可以独立构建。连续键入优化通过同一套已编译名称匹配器和候选上界约束实现。[Cardinal](https://github.com/cardisoft/cardinal) · [EverythingMac 固定提交](https://github.com/seedds/EverythingMac/tree/a362383750a3158478572eeae596c01a2e30690a) · [Oil Find](https://github.com/oil-oil/oil-find)

## 从磁盘到结果行

1. **枚举**。fswalk 在工作线程遍历目录并应用路径、挂载和 glob 规则。扫描请求带进度计数和取消版本。新索引成功完成后，GUI 才替换活动引擎。
2. **存储**。search-cache 将节点放入 slab，以父节点索引连接树。`name_map.rs` 按名称排序，每块最多保存 256 个名称。查询时按需为每块记录相邻字节对，跳过不可能命中的块，其余候选仍交给原有匹配器。唯一名称直接存放节点 ID，同名时再分配列表。槽位重用计数按页分配。搜索和排序携带轻量节点 ID，按需展开路径及元数据。快照以 zstd 压缩，保留有序映射的编码，分块信息不写入磁盘。
3. **查询**。everything-mac-syntax 负责词法及表达式；search-cache 将名称、日期、大小、布尔逻辑和其他谓词合成候选集合。简单名称搜索可并行检查索引键。内容比较按块读普通文件，跨块保留足够重叠。SHA-256 只计算具有同大小候选的文件，并在块之间检查取消状态。
4. **连续输入**。简单 ASCII 字面量在前缀严格延长、旧结果不超过总索引八分之一、范围为空且匹配设置相同时可复用候选。全部文件和仅文件夹各自维护连续输入的适用条件。默认和相关性排序以新查询重排。退格、布尔表达式、Unicode、移动事件、过滤模式或索引切换会回到完整搜索。共用名称匹配器避免快路径和普通路径产生不同语义。
5. **呈现**。完整命中数和全局排序由 Rust 计算。[同一份读页逻辑](../bridge/src/page.rs)对外提供 JSON 和同步访问两种接口，每页最多 256 行。它先校验结果代次、复制页面并释放索引锁，再逐行调用 Swift。回调里的路径指针只在本次调用有效。[Swift 接收端](../Sources/EverythingMacNative/RowDelivery.swift)把路径转成自有字符串，校验返回状态、行数和代次后才交给窗口。两个窗口[共用页缓存](../Sources/EverythingMacNative/ResultPages.swift)，每页 128 行，最多保留 8 页，同时等待至多两次取页。滚动期间先填最后可见的范围。文件属性在另一条队列读取，回填时同时核对行号、文件 ID 和路径。文件动作还需让引擎解析保存的选区身份。
6. **实时和持久化**。监听端校验卷与游标，结合单目录通知和分批核对恢复离线变化。窗口可见时，观察器额外核对当前视口中的本地普通文件，覆盖父目录时间不变的原地写入。事件的结构变化、元数据变化、需要重扫和流终止各自有状态。监控中的目录扫描避免长时间占用引擎锁。GUI 和无界面进程通过配置锁互斥。退出时先写快照，成功才释放句柄。如果写入失败，窗口可以恢复轮询和检索，让用户腾出空间后重试。放弃未保存的更新必须由用户明确选择。
7. **个人目录授权**。界面在收到用户选定目录的操作后才请求系统授权，将该目录记录在当前签名下。打开实时索引时，把新获准的标准目录按现有扫描规则补入，复用其他目录的数据。桌面、文稿、下载、影片、音乐和图片共用这条路径。枚举、恢复快照、监听和补建遵守相同的范围边界。普通媒体子目录可以继续遍历，应用管理的保留位置和图库包在进入前排除。应用程序仅保留包本身，内部文件不作为子树索引。[范围与补建](handbook/INDEX.md)

```text
AppKit 搜索栏 / SwiftUI 类别 / 书签
               │  代次、范围、匹配位
               ▼
Swift 串行引擎队列 → C ABI → 名称索引 / 条件求值 / 排序
               ▲                         │
       视口分页、选区身份            FSEvents / 元数据线程
               │                         │
           NSTableView             原子替换压缩快照
```

EFU 使用相同查询引擎，构造必要的虚拟祖先以保留树关系。对外输出只包括原始记录，保留 Windows 路径拼写和 FILETIME。真实正文、摘要和本机扩展属性不会透过 EFU 读取另一台机器上的同名路径。服务的可见索引与下载根分别配置。HTTP/FTP 下载通过 cap-std 的目录句柄读取，以共享根为边界。

## 原生界面调研

- **IINA** 的 TranslucentView 将 NSGlassEffectView 与内容间距、系统材质放在同一可重用控件内。Everything 采用系统玻璃承载输入、命令和筛选，避免对每个结果单元重复绘制背景。[IINA 源码](https://github.com/iina/iina/blob/develop/iina/TranslucentView.swift)
- **CotEditor** 的 Command Bar 处理焦点、上下键和 VoiceOver，文件浏览器使用系统玻璃按钮及容器。Everything 在 AppKit 搜索栏保留中文输入法的 marked text 和候选操作，列表与搜索框之间有明确的键盘焦点转移。[CotEditor](https://github.com/coteditor/CotEditor)
- **LeaderKey** 的原生窗口唤起和隐藏保持同一个工作上下文。Everything 复用单个搜索窗口，按全局快捷键恢复输入，独立设置窗口可以关闭和重新打开。[LeaderKey](https://github.com/mikker/LeaderKey)
- **Apple** 建议将相关玻璃控件组合，并照顾辅助功能设置。Everything 使用 GlassEffectContainer、原生 glassEffect、玻璃按钮、系统开关和常驻双栏布局 WorkspaceSplit。选中行、表格与长文本保持系统对比度。范围标签和信息面板使用短转场，「减少动态效果」关闭这些过渡，「降低透明度」收敛装饰背景。[Apple Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)

视觉基准是实际窗口合成后的浅色、深色和紧凑截图。系统图标、Quick Look 缩略图以及日期格式会随用户安装的应用和地区变化。macOS 14 起的桌面工作区采用 SwiftUI 和 AppKit。macOS 12–13 使用 AppKit 经典窗口。两套窗口都要用同名多选样本验证右键、拖出、空格预览和回车打开。浏览器版仅用于可选的 HTTP 服务。

![深色文稿搜索与文件信息面板](images/dark.png)

## 开发工具

构建使用 xcrun 选定的 27.x SDK 和 SwiftPM 原生构建后端。工程提供 SwiftUI.State 的显式别名，以便系统 Command Line Tools 可以构建同一套源代码。Rust 使用 rust-toolchain.toml 固定版本。`arm64` 图形主程序的部署目标为 macOS 12.0。macOS 12 和 13 走 AppKit 窗口，macOS 14 起走完整工作区，玻璃 API 在 macOS 26 起使用。应用和 `wx` 通过相对运行路径加载同一个 Rust 动态库。用 `xcrun vtool -show-build` 和 `Tests/release_contract.py` 核对打包后的版本与链接。[macOS 27.2 SDK](https://developer.apple.com/documentation/macos-release-notes/macos-27_2-release-notes)
