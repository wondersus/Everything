# 奶找原生 Mac 应用实战手册

[手册目录](README.md) · [任务路线](routes.json)

给接手窗口、搜索框、表格、权限或设置的编程 Agent。以 1.1.6 的实现为例。先在当前分支找到下文提到的符号，再决定哪些行为仍然成立。构建和仓库约定看 [AI 开发指南](../AGENT_GUIDE.md)，本文只追踪从启动到用户看到、选中、操作文件的这条链路。

| 用户看到的现象 | 先找到这两个位置 | 最有用的证据 |
| --- | --- | --- |
| 启动后窗口跳了一下，或关窗后重新打开多了一扇 | `EverythingMacApp.body`、`SearchWindowDelegate` | 第一帧与稳定帧的窗口编号、位置和尺寸 |
| 低版本新装后看不到引导 | `ClassicApplication.applicationDidFinishLaunching`、`FullDiskAccessReminder.showIfReady` | 配置目录、是否普通启动、当时的主窗口和挂接面板 |
| 选过「稍后」，随后找不到桌面目录 | `PersonalFolder.addressed`、`Model.requestFolderAccess` | 当前搜索范围、目录状态、是否仍在补建 |
| 文字压住拼音、激活后光标不动 | `QueryTextCell`、`AppDelegate.key` | 当前 field editor、选区、组合范围、占位可见性 |
| 输入后闪出空结果，滚动时行内容跳错 | `Model.publishSearch`、`ResultsTable.Coordinator.update` | 发出的查询代次、屏幕代次、元数据版本、可见行范围 |
| 同一文件多条动态一起选中，或预览打开了另一项 | `EventRow.ID`、`Model.resolveSelection` | 先确认操作发生在索引动态还是文件表，两者身份来源不同 |
| 设置切页闪烁或覆盖刚改过的偏好 | `SettingsContent.beginPresentation`、`Preferences.commit` | 窗口会话、当前页、草稿和保存值 |

**先确定本次要保留的行为。** 例如修首启，写下「普通打开 → 显示一次说明 → 选稍后 → 不点搜索框就输入海岸 → 索引完成后出现目标 → 退出重开不再自动弹」。修键盘则加上中文组字和弹层打开时相同按键的预期。文末有可独立运行的验证步骤。避免用用户的真实索引、隐私设置或文件做故障注入。

## 第一步　辨认实际运行的窗口

打开 [App.swift](../../Sources/EverythingMacNative/App.swift) 的 `Main.main()`。判断顺序决定一个测试走不走你改过的代码。`--probe` 有自己的入口。正常路径注册字体和日志，然后按系统版本、`--classic-ui` 与 `--classic-check` 分流。现代分支的 `--sort-check` 也有独立入口。

| 运行环境 | 主窗口 | 影响实现的边界 |
| --- | --- | --- |
| macOS 12 | `ClassicApplication` | 原生 AppKit。授权指南使用「系统偏好设置」和锁形按钮说明 |
| macOS 13 | `ClassicApplication` | 窗口仍用 AppKit，授权路径已切换为「系统设置」 |
| macOS 14、15 | `EverythingMacApp` | SwiftUI 工作区，AppKit 搜索编辑器和结果表，搜索底色使用旧系统材质 |
| macOS 26 | 同一工作区 | 玻璃按钮与窗口材质可用。搜索框的玻璃宿主是 `NSGlassEffectView` |
| macOS 27 | 同一工作区 | 搜索框直接使用 SwiftUI 胶囊玻璃，由 `GlassEffectContainer` 组织相邻控件 |

这个表按项目支持的运行路径划分。编译使用 macOS 27.x SDK，发布目标为 Apple Silicon。检查安装包时还要核对实际可执行文件的 `minos` 和依赖。新系统跑 `--classic-ui` 可以检验经典窗口业务逻辑，无法复现 macOS 12 的 AppKit、系统偏好设置或实际授权行为。不要在仅 macOS 14 可用的 `@Observable Model` 里实现两条窗口都必须执行的工作。适合共享的部分可放在只依赖 Foundation、AppKit 和最低版本可用 API 的类型里。

### 现代工作区有两个到达顺序不固定的入口

1. `Window` 以 `search` 为标识声明唯一的搜索场景，默认尺寸为 1140 × 720 pt。标题使用 `AppProfile.displayName`，从 `Bundle.main` 读取本地化的 `CFBundleDisplayName`。按窗口标识查找窗口，避免切换语言后找不到原窗口。`ContentView` 持有同一个 `delegate.model`。`WindowReader.ReaderView.viewDidMoveToWindow()` 在下一次主队列回调中交出真实窗口，让 SwiftUI 先安装场景代理。见 [AppWindows.swift](../../Sources/EverythingMacNative/AppWindows.swift)。
2. `attachSearchWindow` 只接受第一扇搜索窗口，设置 `EverythingMacSearch` 标识，包装原代理，接入 Quick Look 响应者和遮挡状态通知。另一端 `applicationDidFinishLaunching` 设置 `launched`，必要时异步请求 `openWindow(id:)`。两端都调用 `startIfReady`，由 `launched`、存在窗口、`!started` 三个条件保证启动一次。
3. 常规实例创建配置目录、获取 `instance.lock`，启动本机接口、迁移索引并保存偏好。锁冲突时会试图激活已有进程并退出。排查「新构建没有弹窗」时先看进程路径与配置，防止操作的是先前的安装版。
4. 只在原生输入框属于这扇窗口时指定 `initialFirstResponder`。`showWindow()` 恢复最小化、前置并激活窗口，随后 `model.focusSearch()`。常规启动接入授权引导、按键监听和全局快捷键。`configureLocalSearch` 返回后才执行 `startIndex`，按诊断参数、迁移错误以及快照存在情况选择加载或建索引。权限说明和索引任务可以并行。
5. 外部打开的请求还要追 [SystemIntegration.swift](../../Sources/EverythingMacNative/SystemIntegration.swift) 的 `route`。若启动时已收到待处理 URL，场景监听 `model.ready` 并转交 `pendingURL`。新增一种打开方式时，分别测冷启动、已就绪和窗口隐藏三种入口，确认同一请求只应用一次。

只想查看现成快照时，在现代窗口同时使用 `--profile "$lab/profile" --snapshot --index "$lab/visual.db"`。单传 `--index` 只会改输入文件，程序仍可能按当前配置启动观察并保存检查点。菜单打开快照则由 [openSnapshot](../../Sources/EverythingMacNative/CatalogActions.swift) 主动设置 `snapshotOnly`。下文的 `--ui-check` 和 `--motion-check` 已在启动时开启隔离模式。

### 经典窗口自己管理生命周期

[ClassicApplication.swift](../../Sources/EverythingMacNative/ClassicApplication.swift) 负责生命周期、菜单、查询与文件动作。[ClassicWorkspace.swift](../../Sources/EverythingMacNative/ClassicWorkspace.swift) 负责标题、分类侧栏、共享的 `QueryInputView`、`NSTableView` 和底栏。小于 738 pt 时收起侧栏，标题菜单仍可切换同一组分类。宽窄变化只改布局，保留编辑器、表格和选区。`showWindow` 将焦点交给 `field`，普通窗口沿用 `EverythingClassicWindow` 的位置。`scheduleViewport` 根据可见行加载数据，每页 128 项，最多缓存 8 页。检查快速滚动时，同时核对行的路径与图标。

经典分支正常启动先获取配置锁。锁成功后即调用 `accessReminder.start(in:)`，然后才迁移和启动 IPC。接口启动失败会记日志，依然可以继续准备本地搜索。读取偏好和隐藏项后，先应用布局、外观和快捷键，再显示窗口。`configureLocalSearch` 决定范围，`openIndex` 或 `rescan` 完成后由 `accept` 接管结果和实时更新。`--classic-check` 检查经典列表、文件夹排序和离线行为，会绕过首开说明，不能用来判断真实首次体验。

经典窗口启动时对显式 `--index` 传入 `readOnly: true`。普通启动仍会使用配置目录，手动验收时保留 `--profile`。

### 关窗、切标签、结束进程分别检查

- 现代窗口的 `SearchWindowDelegate.windowShouldClose` 执行 `orderOut` 并返回 `false`，其他代理消息转发给原 SwiftUI 代理。关窗后再点 Dock 由 `applicationShouldHandleReopen` 调用 `showWindow`。观察原窗口编号、查询、分栏和焦点是否保留。给每次显示追加 `setFrame`、`center` 或固定时延的二次定位，很容易制造首帧位移。
- 在搜索窗口有多个标签时，⌘W 先关闭当前标签。`SearchTabs.swift` 里 `keepNavigation`、`selectQueryTab` 和 `travel` 处理各标签的状态与前进后退。它们使用同一套搜索模型和结果表。不要给每个标签另开一个索引写者。
- 完整退出会等待异步关闭。现代分支 `applicationShouldTerminate` 先返回 `.terminateLater`，`model.close` 完成后回复系统。经典分支调用 `engine.close`，保存失败时回复逻辑与现代窗口有区别。检验持久化要真正退出再启动。仅关闭窗口会沿用已有内存状态。

## 第二步　把首次说明、授权和索引范围分开

从 [FullDiskAccessReminder.swift](../../Sources/EverythingMacNative/FullDiskAccessReminder.swift) 入手。`DiskAccessGuide` 根据系统主版本和真实窗口类型生成说明。`FullDiskAccessReminder` 的主线程状态决定何时显示面板。Rust 的 `cn_full_disk_access_status` 提供间接探测结果。正在搜索哪些文件则由引擎当前载入的索引和范围决定。任何一项单独成立都不足以证明其余两项成立。

### 按状态追一次首次启动

| 触发点 | 关键检查 | 能观察到的行为 |
| --- | --- | --- |
| `start(in:)` | 当前配置目录有没有 `full-disk-onboarding-v2` | 缺少标记就安排欢迎说明。旧 `full-disk-reminder-seen`、旧偏好和数据库均不代替新标记 |
| `refresh()` | `checking` 和 `checkAgain` 合并重入，脱离主线程读取状态 | 连续激活时丢弃已过时的中间结果，最后的结果更新 `needsAttention` |
| 首次探测 200 ms 仍未返回 | `status == nil` | 暂按 `.unknown` 尝试展示，慢探测不能无限阻塞欢迎流程 |
| `showIfReady()` | 有待展示的请求，窗口可见、未最小化、是键窗口，应用激活且没有其他附着面板 | 不争抢另一个面板。激活、重新成为键窗口、取消最小化、遮挡改变和面板结束都会提供新的展示机会 |
| 面板实际出现 | 清掉内存中的待展示状态，保存弱引用 `reminderSheet` | 同一时刻只挂一个面板。此时磁盘上仍不应提前出现完成标记 |
| 用户选择按钮 | 仅接受两个明确的按钮响应 | 首次说明通过原子写入记录完成。异常中断不等价于确认，写入失败检查日志和配置目录可写性 |
| 从设置返回或重新启动 | 刷新探测，启动时重新计算搜索范围 | 感叹号可更新，已有索引是否覆盖目标目录还要单独查证 |

未获许可或状态不确定时主按钮进入系统设置，另一个按钮「稍后」也绑定 Esc。探测显示可访问时主按钮是「开始搜索」，仍可选择进入设置。不要硬编码「第一个按钮一定是去设置」。这会在已授权路径上把用户带离搜索。`present()` 也支持用户从感叹号或「帮助 → 完全磁盘访问指南…」重新打开。感叹号对应 `full-disk-access-reminder`，其有无与能否通过帮助重看是两个不同的验收项。

验收深层链接时，从首次引导、「帮助 → 完全磁盘访问指南…」和现代窗口「设置 → 隐私」分别打开系统设置。macOS 27.3 起应进入「隐私与安全」，再手动点「完全磁盘访问权限」查看应用列表。此前版本仍先尝试打开「完全磁盘访问权限」页面。系统设置未运行和正在显示其他页面两种情况都要覆盖。`NSWorkspace.open` 接受请求并不能证明到达目标页。仅检查跳转时保持授权开关不变，实际调整授权后再退出并重新打开应用。

若开关已开，重启后仍出现感叹号，先确认进程来自「应用程序」里的目标版本。检查系统日志中该应用标识所对应的完全磁盘访问授权是否出现签名要求不匹配。公开版采用 ad-hoc 签名，更新可能改变代码身份。只有看到匹配失败才能把这个原因归到当前案例。引导用户只重新添加「奶找」（英文系统中为 Everything），保留其他条目。不要把点击设置按钮、已读引导、单目录可读或系统开关外观当成完整权限，也不要修改系统权限数据库。

### 例子　用户搜索 `desktop/coding/taoan` 没有结果

1. 先分清普通本机索引、只读快照和离线 EFU。核对搜索范围、根目录、忽略规则、当前集合、目录过滤和隐藏记录。确认查询已经完成，排除 `scopeUpdating` 期间暂时没有命中。不要用授权提醒图标判定路径一定可读。
2. [PersonalFolderAccess.swift](../../Sources/EverythingMacNative/PersonalFolderAccess.swift) 中 `PersonalFolder.addressed` 只解析字符串。它能识别 `Desktop/…`、`~/Desktop/…`、当前用户主目录绝对路径及部分带限定符的查询。单独输入 `coding` 无法确定目标在哪个个人目录，不应据此请求读取桌面。
3. 工作区 `WorkspaceResults.requestedFolder` 只在本机模式、允许本机搜索且该目录状态需要授权时提供相应入口。`Model.canRequestFolderAccess` 还会排除正在加载、扫描、关闭、已有请求等时段。经典窗口使用底部「搜索范围…」。逐目录授权限于用户点选的桌面、文稿、下载、影片、音乐或图片。
4. `PersonalFolderAccess.request` 在后台执行请求，成功后把当前代码签名标识写入 `local-folder-access.json`。`confirmedMask` 仅采纳匹配当前签名的记录。重签名可能让旧授权记录不再匹配。`requestFolderAccess` 用 `load(restoringOnFailure:activatingFolder:)` 切换范围，已有有效索引时保留恢复路径。记录已存但当前无法加载时，依照界面提示重开。
5. 检查 [隐私分类](../../engine/fswalk/src/privacy.rs) 与 [搜索范围探测](../../engine/search-cache/src/lib.rs)。可打开废纸篓是探测信号，不能承诺所有路径都能读。影片、音乐、图片里的普通文件可随授权加入。用户资源库、云盘、应用包内部、媒体资料库和[保留位置](INDEX.md#授权与路径边界)仍跳过。不要为了判断是否显示一个帮助按钮就在主线程遍历私人目录，或预取它们的文件图标。

### 第一次索引和空结果使用不同条件

`Model.load` 读取快照时清理旧页和选区，设置 `loading`。`Model.scan` 建立替代索引时可以保留已有的 `ready` 结果。初次没有有效索引时，用户仍可先输入文件名。`changed()` 在未就绪时保留当前输入，加载或扫描完成后按最新状态发起查询。经典窗口的 `submit()` 同样会等待 `ready`，`accept` 再从原生输入框读取文字。

工作区未就绪时优先显示加载或扫描进度。取消、失败且无可用结果时 `needsIndex` 允许就地重试。重试尚未成功时该标志可以仍为真，因此要优先看 `scanning`。经典窗口在底栏提示进度与重试。前一份有效索引仍可用时，后台重建失败不应清空结果。搜索完成的条件见第五步，不能用 `total == 0` 一项提前下结论。

## 第三步　把界面改动放到拥有它的那一层

按 [WorkspaceView.swift](../../Sources/EverythingMacNative/WorkspaceView.swift) 的 `ContentView.body` 顺着读。[WorkspaceSplit.swift](../../Sources/EverythingMacNative/WorkspaceSplit.swift) 中的布局将 `WorkspaceSidebar` 与 `WorkspaceDetail` 保持在同一个窗口中，右侧从上到下是可选标签栏、标题和搜索栏、活动条件、可关闭提示、结果或事件表、底栏。文件信息栏与这列并排。修改顶部控件时保留下面的结果表身份，修改表格时也要确认没有重建上面的编辑器。

### 玻璃、底色和内容分别归谁负责

- 窗口层在 [NativeStyles.swift](../../Sources/EverythingMacNative/NativeStyles.swift) 的 `WindowMaterial`。26 起用系统材质作为容器背景，工作区额外叠加语义窗口底色，深色透明度系数 0.60、浅色 0.54。主窗口在开启 `opaqueWorkspace`、系统降低透明度或增强对比度时用实色。偏好沿用 `Preferences.update`，旧配置缺键时为 `false`。只在主窗口把它传给 `WindowMaterial`，设置窗口和各控件的系统偏好保持独立。
- 交互控件走 `everythingButtonStyle(prominent:)`，26 起选系统玻璃按钮，较老系统回退为有边框的按钮。增加一个工具栏命令时，沿用 `ToolbarItemGroup`、`Button` 或 `Menu`，给图标添加动作名、帮助和开关状态。视图上的符号可以复用，点击范围、选中状态和语义只能归一个控件管理。
- 搜索框分工在 [SearchHeaderStyle.swift](../../Sources/EverythingMacNative/SearchHeaderStyle.swift)、`everythingSearchMaterial` 和 `SearchField.makeNSView`。26 把输入容器放进 `NSGlassEffectView.contentView`，27 由 SwiftUI 对编辑器自身使用胶囊玻璃，14、15 使用系统材质回退。焦点轮廓在 `SearchChrome` 上层，不拦截点击，增强对比度时加粗。27 降低透明度时使用 `.identity` 和文本底色。排查「框还在，字变糊了」先看 AppKit 宿主与玻璃的合成顺序，再查文字颜色。
- 搜索结果用 `NSTableView`，索引动态用 SwiftUI `Table`。两者都要保留内容可读性。索引动态显式关闭交替行底色，并遵循降低透明度分支。把每个单元格包在独立的玻璃、阴影和半透明卡片里，会引入多层合成并改变表格选中对比度。

推荐先用浅深两种系统外观确认图标、正文和路径的层次，再检查窄窗与失焦。要改材质和文字位置时按 [Liquid Glass 界面指南](../LIQUID_GLASS_GUIDE.md) 的几何与实窗墨迹方法验收。代码里的系数是当前设计取值，不适合作为其他控件的默认值。

### 侧栏、右栏和事件高亮是三种动画问题

1. 工具栏左侧按钮和 ⌃⌘S 切换 `model.sidebarVisibility`。`SlidingColumns` 只插值一次进度，左栏以原宽移入，详情使用剩余宽度。拖动分隔线可调整到 184–255 pt。结果表按开合两端中较窄的一端排版可见文字，列边界继续移动，落位后恢复实际列宽。中途反向时保留原有视图、滚动位置、组字和选区。
2. 行内高亮由活动按钮的 `SelectedRowBounds` 锚点和 [SidebarSelection.swift](../../Sources/EverythingMacNative/SidebarSelection.swift) 中的单个 `CALayer` 控制。`SelectionLayerView.show` 遇到短暂缺失的锚点时保留原位置，使用 backing 像素对齐目的位置。同尺寸、纵向变化、存在窗口且允许动效时，从 `presentation()?.position` 开始 0.135 秒缓出。迅速切换「全部文件 → 索引动态 → 全部文件」时要观察半途改向，确认动作没有从上一段终点跳回来。图层不参与命中测试，选中语义由按钮承担。
3. 右侧文件信息由 `model.inspectOpen` 保存意图。详情区可用宽度小于 735 pt 时走弹出面板，否则内嵌宽 224 pt 的检查器，从右侧滑入。阈值取窗口内容宽度扣除左栏后的空间。左栏开合跨越阈值时，同步移出或移入检查器，避免结果表突然跳宽 225 pt。单独切换右栏时仍用 0.20 秒缓出，减少动态效果时取消。跨阈值拖动窗口，再切换侧栏，检查同一时刻只有一个详情内容。
4. 「点一下亮一堆」优先检查身份。[LiveModel.swift](../../Sources/EverythingMacNative/LiveModel.swift) 的 `EventRow.ID` 由 `indexEpoch` 和递减序号组成。最新事件在首行，`updateEvents` 用 `processed - offset` 保持已有记录的序号。相同文件路径、相同时间或相同底层事件编号都可能重复。用这些值直接当作 SwiftUI 行 ID 会使一条选中状态落到多行。每次构造新 UUID 又会使追加动态后原选区消失。验收时选中一条重复记录，再向顶部插入一项，原高亮应跟随记录移动一行。

## 第四步　让编辑器保有焦点和中文组字

[SearchField.swift](../../Sources/EverythingMacNative/SearchField.swift) 里的 `SearchField` 是桥接组件。`QueryInputView` 负责一个坐标系，`QueryTextField` 是控件，编辑期间 AppKit 分配的 `NSTextView` 才是实际接收文字和组合输入的编辑器。这几者承担不同任务。

### 先确认谁在接收键盘

`makeNSView` 只创建一次宿主，`onCreate` 把原生字段交给模型弱引用 `queryField`。`activeQueryEditor` 要求 `field.currentEditor()` 与所属窗口的 `firstResponder` 是同一对象。焦点边框亮起只能说明外观状态改变。要证明能直接输入，应当在关闭欢迎面板后不再点击主窗口，直接键入一段文本，观察查询和结果。

遇到第一键丢失，按下列顺序观察一次。先看窗口是否为 key，是否有 `attachedSheet`，再看字段是否已挂接这扇窗口、是否启用、当前编辑器是否为实际 first responder。最后跟踪 `Coordinator.controlTextDidChange` 和 `Model.changed`。若别的面板正在接收输入，尊重其生命周期。用多次延迟调用 `makeFirstResponder` 反复抢焦点，会打断设置、候选框或用户刚点中的结果行。

### 占位何时隐藏，查询何时提交

| 输入阶段 | 占位与清除按钮 | 查询绑定 |
| --- | --- | --- |
| 字段为空，尚未编辑 | 显示提示和 ⌘F，隐藏清除 | 保留空字符串 |
| 中文输入法产生第一个组合字符 | `NSTextStorage.didProcessEditingNotification` 在字符变化时依据实际长度立即隐藏提示 | `hasMarkedText()` 为真时等待，避免把拼音当成最终查询 |
| 输入法选字或直接输入英文 | 依据真实文本显示尾部按钮 | `controlTextDidChange` 在非组合状态更新 `parent.text` 并调用 `onEdit` |
| 取消组合，内容重新为空 | 存储长度回到零，恢复提示 | 保留最终已提交内容，不能凭借上一次候选串覆盖它 |
| 失焦、清除或外部恢复历史 | 结束编辑时取消监听，清除会把焦点交还字段 | `updateNSView` 仅在未组字且值确实不同的情况下回写 |

`QueryTextCell.setUpFieldEditorAttributes` 把监听限定在当前编辑器的存储对象，`endEditing` 取消订阅。修改输入框时保留这个生命周期。只看 SwiftUI 的空字符串无法知道拼音候选区已经有字。把整个输入框加上 `.id(query)` 会让输入法、撤销栈和插入点跟着视图频繁重置。

`QueryInputView` 将提示与编辑器的前后边对齐，图标和尾部操作有独立空间。`QueryTextCell.drawInterior` 对特定字体静止状态的绘制做了 3 pt 补偿，编辑时仍用原生插入点几何。出现偏移时先确定实际 PostScript 名与 `currentEditor()`，分别量静置和编辑中状态。给整个字段加统一的 `offset` 会同时移动光标与候选位置。字体来源和回退可查 [Typography.swift](../../Sources/EverythingMacNative/Typography.swift)。

### 按键路由要保留短路顺序

- `AppDelegate.key` 先核对主窗口和组合状态，再避开其他窗口、附着面板、书签与匹配弹层。中文输入期间 Return、Esc、方向键先交给输入法。使用修饰键集合判定 ⌘F，保持 ⇧⌘F 可打开高级搜索。
- 在文件查询编辑器中，⌥↑、⌥↓ 浏览历史，↓ 进入结果。结果第一行按无 Shift 的 ↑ 返回搜索框。搜索框中输入空格应插入空格，结果表的空格才走快速查看。Esc 在已编辑且有文字时清除文件查询或动态筛选，其他可处理情形可能隐藏窗口。每个动作都要在有面板和无面板两种上下文确认。
- 经典窗口的 `controlTextDidChange` 会检查组合文字，取消上次待执行任务，并按当前实现等待 20 ms 后提交。现代工作区由偏好控制延迟。两处修改要分别验证，不要默认二者共用同一个编辑代理。

## 第五步　追踪一次查询如何变成可见行

入口看 [Engine.swift](../../Sources/EverythingMacNative/Engine.swift) 的 `Model`，文件表看 [ResultsTable.swift](../../Sources/EverythingMacNative/ResultsTable.swift)。首先记住屏幕可以保留上一代有效结果，同时后台已经发出了下一代请求。这种短暂差异是正常现象，关键在于过期回调不能改写新一代。

### 五类标识分别解决什么问题

| 变量 | 在哪里用 | 不能省略的检查 |
| --- | --- | --- |
| `indexEpoch` | 装载或替换索引、异步文件动作、事件标识 | 回调是否仍属于原来的索引 |
| `generation` | 正在请求的新查询或排序 | 当前查询的票号是否仍等于捕获值 |
| `displayedGeneration` | 屏幕现有行、当前页、选区 | 用户点的行属于哪一份可见结果 |
| `metadataRevision` | 分页、尺寸、时间等补充信息 | 同一结果集内的文件属性是否已经失效 |
| `selectionEpoch` | 点击、后台选区恢复、延迟动作 | 用户是否已改选，旧动作还能否继续 |

`revision` 另外驱动结果表增量刷新。所有变更走 `Model.invalidateTable(immediate:)`。新结果立即绘制一次，分页和元数据按主队列轮次合并。该值不能代替查询票号。`@ObservationIgnored` 的行缓存也不会自行触发所有界面刷新。新增一种异步字段时写明捕获了哪些标识、何时丢弃回复、如何让对应行重绘。

### 一次前台搜索

1. `SearchField.onEdit` 和 `SearchChangeObserver` 都可能通知 `changed()`。模型先对比 `observedSearchState` 去重，再取消旧的防抖工作。就绪时立即推进代次并调用 `cn_cancel`，即使实际提交还要等待，旧结果也已失去发布资格。
2. `submit(background:)` 获得新的票号，记录时间和当前状态，按模式展开宏，带上目录、大小写、匹配标志、集合、排序和隐藏项调用 `engine.search`。前台从零开始，后台优先获取可见起点所在的页。引擎队列保持串行，回到主线程后校验关闭状态与票号。涉及 C 返回值时沿用现有解码与释放路径，避免把指向已释放缓冲区的字节带进异步闭包。
3. `finishSearch` 对前台结果直接发布。后台刷新先向后端索取映射后的选区，若用户恰好点击了别处，按新选区再协调一次。`publishSearch` 一起切换行、高亮和数量，取消旧元数据任务，推进元数据版本并清除旧的在途分页记录，并驱动表格更新。前台新查询会同时清掉界面和后端保留的选区。
4. `emptyResultIsFinal` 要求没有更新索引、没有正在搜索，且显示代次与当前代次相同。`WorkspaceResults` 还核对 `ready`、数量和错误。前台慢搜索超过约 240 ms 才显示轻量反馈。故障复现可用一个确实零命中的查询紧接一个大量命中的查询，核对慢请求期间是否错误展示「没有匹配的文件」。
5. `Model.drew` 只接收对应 `pendingDraw` 的实际绘制。`backendMS`、`submissionToDrawMS`、`inputToDrawMS` 分别描述引擎搜索排序、提交到绘制、键入到绘制。若后者慢，先看防抖、排队、窗口布局和首次可见行绑定。单看底栏毫秒数不足以判断打字体验。

### 滚动、补页与重复使用单元格

[ResultPages.swift](../../Sources/EverythingMacNative/ResultPages.swift) 统一两个窗口的页边界和保留规则。每页 128 行，最多八页，最多两次读页在途。滚动时记录最新视口，旧页完成后回到当前可见范围补缺。背景刷新若让最后一页消失，先取缩短后的末页。切换索引、重扫成功或元数据失效会取消旧请求，避免重用数字行号和旧对象。只在可见列需要时读取属性。检查时快速拖过几十页再立刻输入，确认行名、路径和动作始终指向同一条结果。

[NativeIndex.swift](../../Sources/EverythingMacNative/NativeIndex.swift) 的 `Engine.select` 把待处理的多次选择合并成最后一份，已执行的请求仍由选择代次过滤。快速查看允许在等待期间切换选区或取消。复制、重命名与移到废纸篓没有这种跟随行为，选区已变就取消旧动作。关闭索引前必须先完成所需的保存。保存失败时保留句柄并恢复交互，明确放弃后才关闭。

[RowMetadata.swift](../../Sources/EverythingMacNative/RowMetadata.swift) 把缺失属性交给最多两个并发任务的队列，使用一次 `lstat` 填充一行所需的信息。离开视口的任务可以取消。完成时要复核操作对象、取消状态、显示代次、元数据版本与行路径。不能把慢磁盘属性读取塞到搜索串行队列，也不能在 `tableView(_:viewFor:row:)` 中同步等待远端资源。

`ResultsTable.Coordinator.update` 先更新排序指示，再看版本是否变化。结果数差距大于 `max(128, 可见行数 × 4)` 时用 `reloadData()` 重新绑定当前视口，小变化执行无隐式动画的增删。恢复选区期间有 `suppressSelection` 防止程序操作回流成新点击。新增列时同时核对列标识、宽度保存、隐藏状态、复用单元格旧值清空、元数据缺值以及离线清单。故意从第 130 行滚到远处又返回，确认重复利用的单元格没有残留上一文件的图标或高亮。

## 第六步　从用户点中的对象执行动作

文件表上的选中行号只描述这一刻的排序位置。实时更新会移动行，删除和新增还可能复用引擎槽位。要把「刚才选择的文件」传到异步操作，需要沿用当前身份处理链。

1. `Model.selectionChanged` 把 `IndexSet` 转成半开区间，交给 `cn_select`。不超过 1024 项且路径全部已缓存时会一并提交路径作为回退。大选区不应该在点击瞬间拉取所有路径。
2. `restoreSelection` 和 `applyRestoredSelection` 在新结果上重建范围。计划执行文件操作时使用 `resolveSelection(limit:topLevel:)` 或 `resolveTopSelection`。父文件夹及其子项一起选中时，移动、移入废纸篓等操作需要特别核对顶层去重。`selectedPaths` 可能只是摘要，不能依靠数组长度判断完整选择数量。
3. [FileActions.swift](../../Sources/EverythingMacNative/FileActions.swift) 的 `perform` 在 `selectionLoading` 时会等待结果，并核对选区、索引、查询、活动标签和关闭状态。快捷键、双击、菜单和右键要汇入同一套检查。`offlineCatalog` 的离线记录仅允许受支持的复制路径、复制名称、隐藏等动作。Windows 路径即使看起来像本机路径，也不能顺手打开、探测或删除本机文件。
4. 复现竞态时只用合成目录。例如创建 A、B 两个同名文件，点 A 后立刻切换排序或触发目录变化，随后先验证「拷贝路径」。正确结果应当对应原对象，或在上下文已失效时放弃操作。完成这一步后再考虑有副作用的文件动作。

### 模糊模式与窄窗口

`SearchState.initial(fuzzy:)` 只在初始化和新建标签页时读偏好。菜单快捷键、匹配弹层和标题旁的关闭按钮都通过 `Model.setMatchFlag` 一次更新互斥位。开关变动不等待文本防抖。已展示的空查询可直接沿用，仍在等待中的请求必须经过正常代次检查。搜索框保持相同编辑器实例，弹层关闭后恢复可用的选区。切换时不插入第二行模糊条件。

只给屏幕上需要的名称计算 `FuzzyHighlights`，用原文的 UTF-16 范围，不能把 Rust 字节偏移当作 NSTextField 范围。`ResultsTable.Coordinator.fitColumns` 观察裁剪视图的实际宽度。空间充足时只让尾列填满，空间不足时按各列可压缩的余量连续收窄。手动调整才写偏好。完整时间无法放下时，仅展示日期，完整内容留在工具提示和辅助功能值中。

### 经典列表与完整工作区共用同一个单元格

两套窗口的文字、图标位置都由 [ResultsTable.swift](../../Sources/EverythingMacNative/ResultsTable.swift) 中的 `ResultCell` 处理。根据单元格当前高度和文本实际行高算出中心，再按显示器像素倍率取整。修改字号或密度后，分别检查中文、英文、数字和日期。先选中一行，用高亮上下边缘识别几何中心，再用未选中行对照。测量 `label.frame.midY` 与 `cell.bounds.midY` 的差只能确认控件位置，仍需看字体本身的墨迹、下行部和重音符号是否完整。

经典窗口的 `checkTable` 在有序合成夹具里选中两行，向第一行发送右键事件，检查菜单、选区、拖出资格和文字位置。另用离线 EFU 核对路径可复制但本机操作不可用。在目标系统手动测试时，再右击未选中的第三行，检查菜单切到新目标。向访达的空白测试目录拖出两个本机文件，确认两个副本都到达、源文件仍在。完整工作区的选区与动作验证另见 [文件工作流](WORKFLOWS.md)。

### 空格快速查看只使用一套系统面板

`attachSearchWindow` 将 `PreviewResponder` 插入窗口响应链，保留原 `nextResponder`。Quick Look 开始控制时安装 `PreviewController` 的数据源与代理，结束时移除。`show` 最多使用 1000 个已解析对象，面板已经打开时更新数据，预览中的上下键再路由回表格。关闭可见面板不需要重新解析路径。

macOS 26 起，非全屏打开时先让响应链接管空面板，再在同一次主线程调度中提供 URL 并调用 [reloadData()](https://developer.apple.com/documentation/quicklookui/qlpreviewpanel/reloaddata%28%29)。带着新项目同步开面板，在部分预览提供程序上会阻塞主线程。面板已经可见时，只在 URL 列表发生变化时重载。上下切换先校验选区代次，短选区复用 Rust 已确认的路径。初次打开和超出路径摘要上限的大选区仍然解析文件身份。帮助文档的预览独立于结果选区。

对刚接管的面板，临时把 Quick Look 的空面板移到所有显示器右侧，等待系统放置内容。350 ms 后若面板仍然可见、非全屏且没有与任何屏幕相交，才恢复原位置。`hide` 取消尚未执行的回退。这个处理针对 Quick Look 首帧，不能套用到搜索主窗。若又出现先大框再小框，分别测试文件夹、文本、图片和不支持预览的文件，记录第一帧真正进入屏幕的尺寸，同时检查多屏、快速关闭和再次打开是否有迟到的移位。

## 第七步　设置窗口使用一次会话和两种保存时机

[Preferences.swift](../../Sources/EverythingMacNative/Preferences.swift) 的 `PreferencesView` 用一个 `TabView` 承载通用、索引、共享、隐私四页。宽度 560 pt，高度按主屏可见高度减 130 pt 后限制在 340 至 620 pt。四页使用等大的滚动视口。`SettingsSection` 负责标题、说明和操作行，`SettingsRowStyle` 对齐末端控件。修复顶栏跳动时检查外层尺寸和滚动容器身份，避免按当前文字高度重建整扇窗口。

- **一次打开只建立一次会话。** `SettingsContent` 通过 `WindowReader` 识别 `EverythingMacSettings`，只处理自己的窗口通知。`presented` 保护 `beginPresentation`，`.id(session)` 用于重开时读取新的偏好。关闭时清理快捷键录制状态。切页、打开目录面板再返回、临时切换前台应用时不要重新生成会话 ID。
- **通用项即时保存。** 沿用 `Preferences.update` 和已有错误展示，写入失败应恢复旧值。全局快捷键还要看 [ActivationShortcut.swift](../../Sources/EverythingMacNative/ActivationShortcut.swift) 与 `applyShortcut`，留意系统注册冲突及录制期间触发旧快捷键。登录项用 `SMAppService.mainApp`，开关对应系统状态。测试普通界面无需实际修改登录项。
- **索引范围先编辑草稿。** `draft` 复制当前偏好。`commit` 验证并提交根目录、忽略、包含和模式字段，保留已经即时生效的其他设置。`followSavedScope` 只在草稿仍等于旧值时跟随扫描后的规范化路径。`Model.savePreferences` 和 `applyPreferences` 决定何时重扫。不要因切换标签就触发全盘重建。
- **旧配置仍可载入。** 增加字段时同步检查默认值、`apply`、`values`、重置路径、旧 JSON 缺字段和不可读偏好的处理。经典窗口按字典读取偏好，也要确认共用字段拼写。保存失败或旧文件损坏时保留恢复入口。用户没有要求恢复默认设置时，不能通过删除整份配置来让单项问题消失。

一个能覆盖多个错误的场景是先编辑忽略规则，暂不应用，切换「通用」修改搜索延迟，回「索引」确认草稿仍在，再关闭并重开设置。即时选项应保留，未应用的草稿应舍弃。另一次只在测试配置中应用范围变更，确认扫描开始，重复进入设置不应反复开始新的扫描。

## 第八步　选一次能区分原因的验证

下面各段从仓库根目录执行，沿用第一段创建的 shell 变量。使用空闲的图形会话，确保正在交互的应用来自本次构建。没有构建时先走 [AI 开发指南](../AGENT_GUIDE.md) 的引导与构建。需要第几项就跑第几项，避免为了得到漂亮数字反复点击同一个流程。

### A　准备可丢弃的目录与独立配置

```sh
app="$PWD/build/Everything.app"
wx="$app/Contents/MacOS/wx"
lab=$(mktemp -d /private/tmp/everything-mac.XXXXXXXX)
printf '本次测试目录 %s\n' "$lab"
test -x "$wx" && test -x "$app/Contents/MacOS/Everything"
xcrun vtool -show-build "$app/Contents/MacOS/Everything"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
mkdir "$lab/cli"
printf '%s\n' '{"localSearchEnabled":false}' > "$lab/cli/preferences.json"
python3 Tests/make_fixture.py "$lab/files" --visual
EVERYTHING_PROFILE="$lab/cli" "$wx" --index "$lab/visual.db" scan "$lab/files"
EVERYTHING_PROFILE="$lab/cli" "$wx" --index "$lab/visual.db" search 'exact:海岸田野笔记.md' --count
python3 - "$lab" <<'PY'
import json
from pathlib import Path
import sys

lab = Path(sys.argv[1]).resolve()
root = lab / "files"
assert root.is_dir()
for name in ("normal", "classic"):
    profile = lab / name
    profile.mkdir()
    values = {"root": str(root), "shortcutEnabled": False, "localSearchEnabled": False}
    (profile / "preferences.json").write_text(json.dumps(values), encoding="utf-8")
PY
```

最后一次 CLI 查询应命中一条。两个普通启动配置明确限定根目录，同时关掉自动加入个人目录和全局快捷键。它们特意已有偏好却没有新引导标记，能发现把「存在偏好」误当「已看过说明」的回归。`visual.db` 放在扫描根之外，提供给后面的只读实窗检查。短路径还可减少本机套接字地址过长造成的干扰。如果夹具或配置创建失败就停下排查，不要拿空配置直接运行，默认扫描根可能是 `/`。

### B　首开、再次打开与设置回流

在 macOS 14 及以上先运行第一条。关闭引导后直接输入「海岸」，检查目标记录。用 ⌘Q 正常退出，回到终端核对标记并用同一目录重开。`-W` 会等这次进程结束，⌘W 只隐藏主窗时终端会继续等。macOS 12、13 可直接走下一组经典窗口命令。

```sh
open -n -W "$app" --args --profile "$lab/normal"
test -f "$lab/normal/full-disk-onboarding-v2" &&
  open -n -W "$app" --args --profile "$lab/normal"
```

```sh
open -n -W "$app" --args --classic-ui --profile "$lab/classic"
test -f "$lab/classic/full-disk-onboarding-v2" &&
  open -n -W "$app" --args --classic-ui --profile "$lab/classic"
```

两组各自的首开都应显示欢迎说明。按实际探测结果选择「稍后」或「开始搜索」，保持系统权限不变。正常退出后重开不应再自动弹出，仍能从帮助菜单手动打开。若要验收真实授权或从安装盘复制后的系统设置定位，应另外使用获准的测试账户和目标安装包，保留当时系统版本、签名、路径及操作前后状态。这里关闭了自动加入个人目录，不能凭本组夹具证明真实桌面已纳入搜索。

### C　原生工作区自动检查

以下命令仅用于 macOS 14 及以上，选对应的测试。低版本走经典入口，传入仅现代工作区识别的诊断标志不会执行预期的自动验收。

```sh
open -n -W "$app" --args --profile "$lab/feature-profile" \
  --feature-check "$lab/features.json"
python3 - "$lab/features.json" <<'PY'
import json, sys
from pathlib import Path
report = json.loads(Path(sys.argv[1]).read_text())
assert report["error"] is None and report["checks"], report
print("原生功能检查通过数", len(report["checks"]))
PY
```

[FeatureCheck.swift](../../Sources/EverythingMacNative/FeatureCheck.swift) 的 `checkDiskAccessReminder` 在真实 AppKit 窗口中注入状态和设置动作，适合验证探测延迟、已有面板占用、未显示窗口、旧标记、被中断的首次引导和按钮分支。设置替身不会真的开启系统授权。迭代时检查具体断言，避免把历史检查总数写死为验收门槛。

```sh
open -n -W "$app" --args --profile "$lab/ui-profile" \
  --index "$lab/visual.db" --ui-check "$lab/window"
python3 - "$lab/window" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
if (p / "error.txt").exists():
    raise SystemExit((p / "error.txt").read_text())
checks = json.loads((p / "ui-check.json").read_text())
assert "The launch window accepts search keystrokes without a click" in checks
samples = {s["state"]: s for s in json.loads((p / "field-geometry.json").read_text())}
required = {"light-empty", "focused-Chinese", "unfocused-Chinese", "dark-inspector-focused",
            "dark-inspector-idle", "high-contrast-mixed", "compact-long-query", "events-placeholder"}
assert required <= samples.keys(), required - samples.keys()
for key in sorted(required):
    row = samples[key]
    assert abs(row["inkOffsetPt"]) <= 1 and row["textContrast"] >= 4.5, row
for name in ("pinyin-marked.png", "pinyin-marked-dark.png"):
    assert (p / name).is_file(), name
print("窗口检查通过数", len(checks), "截图目录", p)
PY
```

重点看 [WorkspaceCheck.swift](../../Sources/EverythingMacNative/WorkspaceCheck.swift) 生成的截图和 [SearchInkCheck.swift](../../Sources/EverythingMacNative/SearchInkCheck.swift) 测量值。缺图、报告缺失或超时都需要说明。测量通过后仍按实际输入法走一次候选、取消、确认与失焦，留意中英文混排、窄窗长路径和清除按钮是否互相遮挡。

### D　只复查受影响的其他路径

改了侧栏动画，在空闲的现代工作区执行下面这组。检查 [SidebarMotionCheck.swift](../../Sources/EverythingMacNative/SidebarMotionCheck.swift) 内的动作与输出，分别看点击到选中、工具栏开合时的详情区位置和宽度，以及回调间隔。运行[几何回归检查](../../Tests/sidebar_motion.py)时保持窗口位于前台，勿手动拖动窗口。无右栏时，结果区左缘加宽度应始终等于窗口内容宽度。另在 900 pt 宽的窗口收起左栏、打开文件信息，再呼出左栏，检查右栏平滑让出位置并切换为弹层。显示器刷新率和测试窗口是否被遮挡都会影响对比。

```sh
open -n -W "$app" --args --profile "$lab/motion-profile" \
  --index "$lab/visual.db" --motion-check "$lab/motion.json"
python3 Tests/sidebar_motion.py "$lab/motion.json"
```

改了保存或实时更新，选择对应的普通进程测试。它会在独立临时目录预置新引导标记，验证首次建库、索引变化、正常退出和离线变化补录。此测试刻意跳过首开说明，不能代替 B。

```sh
TMPDIR="$lab" python3 Tests/live_profile.py "$app"
TMPDIR="$lab" python3 Tests/live_profile.py "$app" --classic-ui
```

验证经典列表时使用三项明确的文件夹夹具。运行后检查返回数量以及 `error`。Windows 离线清单的另一组夹具见 [verify.sh](../../scripts/verify.sh)。

```sh
mkdir -p "$lab/folders/Coding" "$lab/folders/older-coding" "$lab/folders/coding-draft"
EVERYTHING_PROFILE="$lab/cli" "$wx" --index "$lab/folders.db" scan "$lab/folders"
open -n -W "$app" --args --profile "$lab/sort-profile" \
  --index "$lab/folders.db" --classic-check "$lab/classic-sort.json"
python3 - "$lab/classic-sort.json" <<'PY'
import json, sys
from pathlib import Path
report = json.loads(Path(sys.argv[1]).read_text())
assert report["error"] is None and report["rows"] == 3, report
print("经典窗口目录排序通过")
PY
```

## 交给下一位 Agent 的最短记录

把下列字段填入交接说明，按实际完成的检查删减。运行历史与平台覆盖边界见 [验收基线](../VALIDATION.md)，底层实现看 [工程设计](../ENGINEERING.md)，面向用户的菜单和语法见 [使用手册](../USER_GUIDE.md)。

```text
起点与产物　提交、应用版本、构建号、可执行文件路径、SDK、minos
实际运行　系统版本、窗口分支、外观、字体、缩放比例、辅助功能
复现　合成夹具、起始配置、最短操作、期望与观察值
修改　涉及的文件与符号、状态或事件的先后关系、要保留的不变量
证据　执行过的命令、报告与截图位置、异常或未覆盖的入口
待确认　哪些是注入状态，哪些是系统实测，哪些版本仍需目标设备
```

公开分享前用合成数据复现并筛掉个人路径、文件名、截图中的私有内容和本机配置。只有分支逻辑或静态可用性检查时，明确写下这一点。下一位维护者据此可以直接补缺少的系统实测，无需重跑所有已覆盖场景。
