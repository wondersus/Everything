# Everything 1.1.7

Everything 为 Apple Silicon Mac 建立本地文件索引，支持按名称、路径、日期和类型搜索。打开结果可用 Quick Look 预览，也可以直接跳到访达。最低系统版本为 macOS 12.0，构建使用 macOS 27.2 SDK。

## 1.1.7 固定左侧栏宽度（构建 63）

- **给文件名多留一点空间。** macOS 14 起，左侧栏固定为 184 pt，分隔线不再支持拖动调宽。按 ⌃⌘S 或点左上角的侧栏按钮即可开合，滑动途中再按一次即可折返。右侧文件信息面板照常使用。macOS 12–13 的经典窗口保持原有的 186 pt 侧栏。
- **应用名称统一为 Everything。** 在中文和英文系统中都可以从「应用程序」打开 Everything。升级时先退出旧版，将安装盘中的 Everything.app 拖到「应用程序」并替换。现有索引和设置会保留。公开版为 ad-hoc 签名，未经 Apple 公证，系统可能要求重新确认权限。

**English**　The app is named Everything in every system language. On macOS 14 or later, the left sidebar is fixed at 184 pt. Toggle it with ⌃⌘S or the toolbar button. Press again mid-slide to reverse direction. The file inspector still opens on the right. The classic window on macOS 12–13 keeps its 186 pt sidebar.

[下载 Mac 版 · Download for Mac](https://github.com/wondersus/Everything/releases/download/v1.1.7/Everything-1.1.7-arm64.dmg) · [安装与升级](RELEASE.md#安装字体和升级) · [使用手册](USER_GUIDE.md)

## 1.1.5 左侧栏平滑开合（构建 61）

- **左侧栏展开时不再突然跳半栏。** 在 macOS 14 及以上，点左上角边栏按钮或按 ⌃⌘S，搜索框与结果列表一起移动。滑到一半再次点击，可从当前位置折返。
- **继续刚才的搜索。** 保留输入焦点、组字状态和文件选区。窄窗中的「高级搜索」按钮保持原位，右侧文件信息面板会随可用空间调整。
- **按习惯使用。** 拖动分隔线可以调整侧栏宽度。开启系统的「减少动态效果」后，展开和收起会立即完成。macOS 12–13 继续使用经典窗口。

**安装**　适用于 Apple Silicon Mac，macOS 12 及以上。退出 Everything，将安装盘中的应用拖到「应用程序」并替换旧版。沿用现有索引和设置。公开包为 ad-hoc 签名，未经过 Apple 公证，macOS 可能要求重新确认权限。

[下载 Mac 版](https://github.com/wondersus/Everything/releases/download/v1.1.5/Everything-1.1.5-arm64.dmg) · [使用手册](USER_GUIDE.md) · [实窗对比与测量方法](VALIDATION.md#115-左侧栏开合)

## 1.1.4 在长列表里连续操作（构建 60）

- **翻页时也能直接改词。** 连续拖动滚动条时，优先取最后停下的可见页。编辑搜索词会取消旧查询，减少等待过期文件属性的时间。
- **预览跟着选择走。** 按空格立即换行会预览新选中的文件。面板尚未出现时再按空格，可取消打开。快速多选、右键操作与拖出使用已核实的文件身份。
- **文件刚改完，大小更快跟上。** 开启实时更新时，两个窗口都会优先核对屏幕上的本地文件。原地保存、文件名不变时，也不必等整个目录轮到下一次检查。
- **隐藏窗口后继续索引。** 修复完整工作区在隐藏最后一个窗口时可能直接退出的问题。重新唤回时可以搜到期间新建的文件，⌘Q 仍会保存并退出。
- **经典窗口。** macOS 12–13 可用 ⌘F 从帮助或隐藏窗口回到搜索框。键盘在编辑文字时保留编辑快捷键。桌面未授权、空清单和没有命中有不同提示，刷新后保留仍然有效的选择。
- **保存失败可以重试。** 退出时保存失败，可以继续用现有索引搜索，解决问题后再次退出。只有明确选择放弃时才丢弃未保存的索引更新。
- **安装。** Apple Silicon，macOS 12 起。覆盖应用即可，保留现有设置和本机索引。公开包为 ad-hoc 签名，未经过 Apple 公证。系统可能要求重新确认权限。

[下载 Mac 版](https://github.com/wondersus/Everything/releases/download/v1.1.4/Everything-1.1.4-arm64.dmg) · [使用手册](USER_GUIDE.md) · [测试方法与实测数据](VALIDATION.md#114-连续操作和索引安全)

## 1.1.3 更轻的工作区（构建 59）

- **在 macOS 12–13 上快速筛选。** 宽窗用侧栏，窄窗点标题。缩放窗口时保留查询、文件类型和多选。搜索框右侧可以筛选文件夹、切换模糊搜索或调整匹配条件。中文组字时让出占位提示，确认文字后再搜索。
- **按自己的习惯使用经典窗口。** 按 ⌘, 调整外观、透明度、行距、结果列与全局唤起。按 ⌘/ 查看语法。大列表按可见范围取回数据，快速滚动后仍按文件身份操作。[宽窗](https://github.com/wondersus/Everything/blob/v1.1.3/docs/images/classic.png) · [窄窗](https://github.com/wondersus/Everything/blob/v1.1.3/docs/images/classic-compact.png)
- **macOS 14–15 的控件。** 搜索栏圆形按钮保持等宽等高，高级搜索的文件夹按钮与输入框等高。

- **在窄窗口里切换搜索。** 按 ⌘T 打开多个查询。收窄窗口时，当前标签和关闭键仍然可见。只有选中项保留高亮和勾选标记。
- **把注意力留给文件。** 侧栏的「索引设置」、底部的刷新和搜索范围入口收起了常驻底板。整行仍可点，刷新和范围入口的点击高度一致。
- **只处理选中的那一项。** 点条件标签移除一个筛选条件。书签右侧用「…」管理，历史记录右侧用「×」移除单条。按 ⌘/ 打开语法帮助，可直接拷贝或使用示例。
- **升级。** 适用于 Apple Silicon 和 macOS 12 及以上版本。标签页、书签和历史面板属于 macOS 14 起的完整工作区，macOS 26 起使用原生 Liquid Glass。沿用现有索引、偏好和字体设置。公开版采用 ad-hoc 签名，未经 Apple 公证。若系统提示，请重新确认原有文件访问权限。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.1.3/Everything-1.1.3-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [使用手册](USER_GUIDE.md) · [实窗验收](VALIDATION.md#113-控件层级和窄窗)

**English summary**

On macOS 12–13, a new sidebar collapses into the title menu, keeping your search and selection. Toggle fuzzy matching with ⌥⌘F, open examples with ⌘/ and adjust appearance, columns and the global shortcut with ⌘,. On macOS 14 and later, the active search tab and its close button stay visible in narrow windows. Sidebar and status controls keep their click targets with less visual weight. Manage a bookmark, remove a single history entry or use an example from ⌘/ without losing your place. The app runs on Apple Silicon with macOS 12 or later. This build is ad-hoc signed and has not been notarized by Apple.

## 1.1.2 表单与菜单（构建 58）

- **高级搜索。** 按 ⇧⌘F 打开。文件夹按钮和路径框等高。「重复项」和其他输入框左右对齐。选中「相同内容（SHA-256）」时，菜单仍保持原宽。
- **统一控件。** macOS 26 起，重复项、搜索延迟、外观及导出格式的原生弹出菜单使用单层系统玻璃。匹配选项复用文件夹控件。设置、书签、远程清单与批量重命名的同类操作沿用相同尺寸。
- **升级。** 适用于 Apple Silicon，macOS 12 起。高级搜索适用于 macOS 14 及以上版本，早期系统保留原生标准控件。沿用现有索引和偏好。公开构建使用 ad-hoc 签名，未经 Apple 公证。系统若要求重新确认，请复核原有授权。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.1.2/Everything-1.1.2-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [使用手册](USER_GUIDE.md) · [界面验收](VALIDATION.md#112-表单与菜单)

**English summary**

Advanced Search now aligns the folder button with its path field. The duplicate selector keeps a stable width for all four options. On macOS 26 and later, the pop-up buttons use one glass surface with native menu tracking. The Apple Silicon build runs on macOS 12 and later. Advanced Search requires macOS 14. The app is ad-hoc signed and has not been notarized.

## 1.1.1 控件与响应速度（构建 57）

- **权限提示不再挤动标题。** 左上角的角色图标更大。感叹号紧跟应用名称，出现和消失时名称保持原位。经典窗口的搜索框也停在原处。
- **共享设置更清楚。** 协议、地址和下载目录靠同一条右边线。macOS 27 可拖动分段选择器切换协议。点「选取…」打开目录面板，点「开始共享」才会发布。运行时显示实际协议和目录，停止后可以重新编辑。
- **统一交互。** macOS 26 起使用系统玻璃按钮、编辑区和分段控件。macOS 14–15 保留原生标准控件。macOS 12–13 加强选中行文字、搜索命中高亮、文件夹与模糊开关，并可按 ↓ 从搜索框进入结果。
- **少做重复工作。** 将菜单和慢查询提示的变化限制在相应视图，合并分页刷新，宽窗滑动侧栏时交给系统调整末列。批量重命名在后台计算预览，过期结果不能提交。缩减图标缓存，开发资料和历史截图随源码归档交付。
- 适用于 Apple Silicon、macOS 12 起。界面为简体中文。升级沿用现有索引、书签和偏好。公开包为 ad-hoc 签名，未经 Apple 公证。若系统要求，请复核原有授权。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.1.1/Everything-1.1.1-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [使用手册](USER_GUIDE.md) · [实测数据与边界](VALIDATION.md#111-控件与响应速度)

**English summary**

The permission badge no longer moves the title or the classic search field. Sharing settings show the active protocol and folder, with draggable tabs on macOS 27. The app does less work during search and sidebar resizing. Development guides and reference screenshots remain in the source archive. The Apple Silicon build supports macOS 12 and later. It is ad-hoc signed and has not been notarized.

## 1.1.0 模糊搜索与快速查看（构建 56）

- **只记得几个字也能找。** 用 ⌥⌘F 或点搜索框最右边的「匹配选项 → 模糊搜索」。输入 `海记` 可以找到「海岸田野笔记.md」，`folder: cdng` 可以找到 Coding 文件夹。命中的字会在名称中标出。再按一次，保留原文切回普通搜索。
- **可以只开一次，也可以设为默认。** 「设置 → 通用 → 默认使用模糊搜索」影响启动和新建标签页，旧标签和书签保留自己的匹配方式。macOS 12–13 在工具栏切换，在「搜索」菜单设默认。升级仍从普通模式开始。
- **快速查看。** macOS 26 起调整空格预览的打开顺序，减少等待文件提供程序时的停顿。↑ ↓ 直接切换已确认的选中项，相同路径不重复加载。
- **小窗口也看得清。** 文件列根据可用宽度排布，容纳不下完整时间时显示短日期，悬停可看完整值。侧栏计数和搜索控件为紧凑窗口留出空间。设置页分组更清楚，切换不会改变窗口大小。
- **继续使用原有索引。** 两种模式共用查询引擎，无需再建索引。修复逐字输入经过 and 或 not 时，结果有时和一次性输入不一致的问题。脚本可用 `wx search --fuzzy` 或 `wx live --fuzzy`。
- Apple Silicon，macOS 12 起，界面为简体中文。安装盘采用 ad-hoc 签名，未经 Apple 公证。升级后如系统要求，请复核已有权限。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.1.0/Everything-1.1.0-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [用法与示例](USER_GUIDE.md#模糊搜索) · [测试方法与边界](VALIDATION.md#110-模糊搜索与快速查看)

**English summary**

Press ⌥⌘F and type `cdng` to find Coding. Switch back without retyping or set a default for launch and new tabs. Both modes use the same index. Quick Look opens with less main-thread waiting on macOS 26 and later. Compact windows adapt the results columns and keep the full timestamp available on hover.

## 1.0.9 主窗口实色背景（构建 55）

- **更容易阅读长列表**　macOS 26 及以上，在「设置 → 通用」打开「关闭透明效果」。主窗口立即使用跟随浅深主题的实色背景，搜索框、按钮、工具栏和设置窗口保留原材质。
- **按自己的习惯选择**　新装和升级都保持原来的默认外观。开关自动保存，随时可切回。系统辅助功能仍然优先。旧系统保留原有界面。
- 公开版为 Apple Silicon 构建，使用 ad-hoc 签名，尚未经 Apple 公证。升级后如系统要求，请重新确认原有授权。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.0.9/Everything-1.0.9-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [外观说明](USER_GUIDE.md#外观迁移和文件位置) · [验收范围](VALIDATION.md#109-主窗口实色背景)

**English summary**

On macOS 26 and later, choose 关闭透明效果 in Settings → General to give the main window a solid background. The search field, toolbar, buttons and Settings window keep their existing materials. The choice is saved and respects system accessibility settings. The default appearance is unchanged.

## 1.0.8 完全磁盘访问指南（构建 54）

- **macOS 27.3 起**　点引导中的「打开系统设置」进入「隐私与安全」，再点「完全磁盘访问权限」这一行。首次打开、感叹号、帮助菜单和「设置 → 隐私」都说明了这一步。[Apple 已停用原直达链接](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)。
- **macOS 12 至 27.2**　保留原来的直达链接。打不开时可按指南中的系统路径进入。
- **开关已开，重启后仍有感叹号**　旧授权可能与新版本签名不匹配。选中权限列表中的 Everything，点「−」移除旧条目，再点「＋」从「应用程序」重新添加，按系统提示确认并重启应用。也可仅授权需要的个人文件夹。

[下载 Apple Silicon 安装盘](https://github.com/wondersus/Everything/releases/download/v1.0.8/Everything-1.0.8-arm64.dmg) · [安装与校验](RELEASE.md#安装字体和升级) · [权限说明](USER_GUIDE.md#本地文件和隐私) · [验收范围](VALIDATION.md#108-完全磁盘访问指南)

**English summary**

On macOS 27.3 and later, open Privacy & Security from the guide, then click Full Disk Access. Earlier versions keep the original direct link. If access still fails after restarting, remove the stale entry and add Everything from Applications again. This Apple Silicon release is ad-hoc signed and has not been notarized by Apple.

## 1.0.7 更多本地文件和经典窗口升级（构建 53）

- **找到自己保存的照片、音乐和影片**　桌面、文稿、下载、影片、音乐和图片均可按目录加入。默认范围包含应用程序。试试在「图片」里存一张照片，按文件名或 `path:Pictures/ ext:heic` 搜索。
- **保留应用资料的边界**　搜索结果保留应用本身，跳过包内文件。仍排除照片图库、音乐和电视等 App 的默认托管目录、用户资源库和 iCloud。如果将应用的媒体文件移到了自定义普通目录，请在「索引」里手动忽略该位置。[搜索范围与限制](USER_GUIDE.md#本地文件和隐私)
- **在旧系统上直接操作结果**　macOS 12–13 经典窗口增加右键菜单、多选、拖出本地文件、空格快速查看和列排序。两套窗口共用列表文字与图标的居中布局。离线 EFU 记录不能拖成真实文件。

**升级后**　将 [Everything-1.0.7-arm64.dmg](https://github.com/wondersus/Everything/releases/download/v1.0.7/Everything-1.0.7-arm64.dmg) 里的应用拖入「应用程序」。在 macOS 12–13 打开窗口底部的「搜索范围…」，macOS 14 起打开「设置 → 隐私」。按需授权，或开启完全磁盘访问后退出并重新打开。已有索引会按新范围调整。公开版使用 ad-hoc 签名，升级后系统可能要求再次授权，尚未经过 Apple 公证。

[安装与校验](RELEASE.md#安装字体和升级) · [验收范围](VALIDATION.md#107-搜索范围与经典窗口) · [开发手册](https://github.com/wondersus/Everything/tree/v1.0.7/docs/handbook)

**English summary**

Search ordinary files in Movies, Music and Pictures alongside Desktop, Documents, Downloads and Applications. Everything skips app internals, photo libraries and default app-managed media folders. The classic macOS 12–13 window gains multi-selection, context menus, dragging local files, Quick Look and sortable columns. Review folder access after updating. The Apple Silicon build is ad-hoc signed and has not been notarized by Apple.

## 1.0.6 首次打开与搜索范围（构建 52）

- **首次打开就看到指南**　macOS 12 起的两套窗口共用同一份引导。已有设置、旧索引或权限检测结果都不会跳过说明。从旧版升级也会看到一次，明确选择后不再自动弹出。
- **按自己的需要授权**　可打开对应系统的设置，或选「稍后」先搜索当前可读文件。已开启权限可直接开始搜索。「帮助 → 完全磁盘访问指南…」始终可用。授权后请退出并重新打开 Everything。[各版本设置路径和单目录授权](USER_GUIDE.md#本地文件和隐私)
- **建索引时可以先输入**　首次索引显示进度，就绪后自动搜索。扫描取消或失败时可直接重试。[验收范围](VALIDATION.md#106-首次打开与搜索范围)

下载 [Everything-1.0.6-arm64.dmg](https://github.com/wondersus/Everything/releases/download/v1.0.6/Everything-1.0.6-arm64.dmg)，将应用拖入「应用程序」。公开版采用 ad-hoc 签名，尚未经 Apple 公证。[安装、字体和升级](RELEASE.md#安装字体和升级)

**English summary**

Both the classic and modern windows now show a one-time guide on macOS 12 and later, including after an upgrade. Full Disk Access is optional. Choose Later to search the current scope or reopen the guide from Help. Type while the first index builds and Everything will search when ready. The Apple Silicon build is ad-hoc signed and has not been notarized by Apple.

## 1.0.5 空格预览、界面可读性与搜索性能（构建 51）

- **空格预览**　修复 macOS 26 及以上系统中，快速查看文件夹时先闪出大空框再缩小的问题。文件夹、文本和图片仍由 Quick Look 按内容确定尺寸。
- **明暗主题**　降低主窗口的背景透明度，减轻彩色壁纸对文件名、路径和日期的干扰。保留搜索框和工具栏的 Liquid Glass。启用「增强对比度」或「减少透明度」时，主窗口使用实色底。
- **搜索与内存**　文件名和路径查询可以跳过无关的索引块。连续输入后退格时，应用可复用同一搜索范围内的近期结果。加载本地索引和 EFU 离线清单时减少内存分配。[测试条件与结果](VALIDATION.md#105-预览与搜索)

下载 [Everything-1.0.5-arm64.dmg](https://github.com/wondersus/Everything/releases/download/v1.0.5/Everything-1.0.5-arm64.dmg)，将应用拖入「应用程序」。公开版采用 ad-hoc 签名，尚未经 Apple 公证。[安装、字体和升级](RELEASE.md#安装字体和升级)

**English summary**

Quick Look opens folders without briefly showing an oversized empty panel on macOS 26 and later. Light and dark themes reduce wallpaper bleed through the search window. Selective name and path searches skip unrelated index blocks, and loading local indexes and offline EFU lists uses less memory. The Apple Silicon build is ad-hoc signed and has not been notarized by Apple.

## 1.0.4 索引动态的表格和选中状态（构建 50）

- 「索引动态」与文件结果页采用一致的表格样式，取消交替行底色。「动态」列显示新建、删除、重命名、修改等常见操作。
- 多条记录即使共用同一文件系统事件 ID，单击也只选中一行。实时插入新动态后，原记录仍保持选中。[验收记录](VALIDATION.md#104-索引动态)

下载 `Everything-1.0.4-arm64.dmg`，将 Everything 拖入「应用程序」。系统若要求重新确认桌面读取权限，可在「设置 → 隐私」选择「授权桌面」。[安装与升级](RELEASE.md#安装字体和升级)

**English summary.** The Index Activity table matches the file results, with a uniform row background and clear labels for common actions. Clicking a row selects only that record, even if multiple records share a filesystem event ID. New activity can appear above the selected record without moving the selection to another record.

## 1.0.3 修复启动时的窗口跳动（构建 49）

SwiftUI 现在统一设置启动窗口的尺寸和位置，修复窗口显示后突然跳到另一位置的问题。打开窗口后仍可直接键入搜索。

在 macOS 27.2.1 上复测了首次打开和两组已保存的窗口位置与尺寸。七次启动中窗口中心均保持稳定。[验收记录](VALIDATION.md#103-启动窗口位置)

下载 `Everything-1.0.3-arm64.dmg`，将 Everything 拖入「应用程序」。系统若要求重新确认桌面读取权限，可在「设置 → 隐私」选择「授权桌面」。[安装与升级](RELEASE.md#安装字体和升级)

**English summary.** The search window now opens at its default or restored position without jumping after it appears. You can still start typing as soon as it opens. Seven launch checks passed on macOS 27.2.1, covering a fresh window and two saved positions and sizes.

## 1.0.2 权限提示与 macOS 26 搜索框（构建 48）

- **权限提示。** 窗口就绪后检查完全磁盘访问权限。检测结果不明确时，首次启动也会提供可选引导。已有设置或索引的用户可通过感叹号打开引导。
- **macOS 26 搜索框。** 使用 AppKit 的 `NSGlassEffectView` 承载原生编辑器，让搜索框使用系统液态玻璃材质，同时沿用现有的输入焦点、组字和键盘操作。

权限提示和窗口回归在 macOS 27.2.1 上通过。AppKit 玻璃实现通过 macOS 26.5 SDK 类型检查，原生玻璃宿主也已在 27.2.1 上验证。macOS 26 上的实际显示仍待实机验收。[验证范围](VALIDATION.md#102-权限提示与-macos-26-搜索框)

下载 `Everything-1.0.2-arm64.dmg`，将 Everything 拖入「应用程序」。系统若要求重新确认桌面读取权限，可在应用的「设置 → 隐私」选择「授权桌面」。[安装与升级](RELEASE.md#安装字体和升级)

**English summary.** First launch now offers optional Full Disk Access guidance when the app cannot determine the permission status. Existing users can open the guidance from the exclamation mark. On macOS 26, the search field uses AppKit's native Liquid Glass view. Regression checks ran on macOS 27.2.1. The glass implementation passed type checking with the macOS 26.5 SDK. Visual verification on macOS 26 is pending.

## 1.0.1 新图标（构建 47）

- 侧栏和经典窗口使用放大的透明角色图标。访达、程序坞和启动台使用白瓷底版本。
- 中英文仓库首页、界面导览和随包手册同步更新图标及当前界面图。

下载 `Everything-1.0.1-arm64.dmg`，将 Everything 拖入「应用程序」。macOS 若要求重新确认桌面读取权限，可在应用的「设置 → 隐私」选择「授权桌面」。[安装与升级](RELEASE.md#安装字体和升级)

**English summary.** Everything uses a larger transparent mascot inside the app and a white porcelain icon in Finder, the Dock, and Launchpad. The update supports Apple Silicon Macs on macOS 12 and later.

## 1.0.0 开窗即搜（构建 46）

[查看 Liquid Glass 界面](https://wondersus.github.io/Everything/?lang=zh) · [观看实机演示](https://wondersus.github.io/Everything/?lang=zh#demo) · [Explore in English](https://wondersus.github.io/Everything/?lang=en)

- **打开 Everything 直接键入。** 搜索框会在窗口打开时接收键盘输入。中文输入法组字时，占位提示随即消失。按 ↓ 可以从搜索框进入结果，按 ⌘F 回到搜索框。
- **原生 Liquid Glass 工作区。** 搜索框、侧栏和工具栏跟随系统外观。按空格用 Quick Look 预览。宽窗里的文件详情从右侧滑入。Apple Silicon Mac 从 macOS 12 起可运行，原生 Liquid Glass 从 macOS 26 起可用。
- **沿用已有索引和设置。** 升级后若出现「桌面未加入索引」，可在「设置 → 隐私」重新授权桌面。补建期间可继续搜索当前索引。[搜索范围与权限](USER_GUIDE.md#本地文件和隐私)

下载 `Everything-1.0.0-arm64.dmg`，将 Everything 拖入「应用程序」。公开版采用 ad-hoc 签名，尚未经 Apple 公证。下载安装盘、源码与 `SHA256SUMS` 后，可在下载目录运行 `shasum -a 256 -c SHA256SUMS`。[安装与升级](RELEASE.md#安装字体和升级)

**English summary.** Everything 1.0.0 is the stable release for Apple Silicon Macs. The search field takes keyboard focus on launch. System Liquid Glass is available on macOS 26 and later, with a classic AppKit window on macOS 12 and 13. Existing indexes and preferences carry over. If macOS asks for Desktop access after the update, grant it from Settings → Privacy.

## 0.21.16 文件名前缀搜索与批量索引更新（构建 44）

- **查找一组相似文件名更快。** 输入 `startwith:source-099` 查找指定开头的名称，或用 `Report-01*.pdf` 找一批报告。引擎可直接定位到有这个前缀的名称，再逐项检查剩余条件。在 16 万个合成文件上，第一条查询的引擎 p95 从 11.437 降至 0.082 ms。
- **一次改动成千上万个文件时，后台更快交还索引锁。** 批量创建和属性变化共用一次目录覆盖判断。8,192 条混合事件的计划耗时中位数从 1,380.271 降至 6.289 ms。打开已有快照时，验证索引结构所需的临时内存也更少。
- **导出路径和读取大页结果更轻。** 导出 25,000 条纯文本路径的端到端中位耗时从 69.58 降至 28.25 ms。`wx live` 接收同一页 4,096 条结果时，客户端峰值内存中位数从 11.05 降至 7.67 MiB。[测量条件、对照组与复现命令](VALIDATION.md)
- **从公开版 0.21.10 升级**，新授权的下载目录会优先进入索引。首次启动可选择扩大搜索范围或稍后处理；现代工作区名称右侧的感叹号可重新打开说明。已有索引可继续使用。[本地文件和隐私](USER_GUIDE.md#本地文件和隐私)

**安装**　Apple Silicon、macOS 12 起。下载本版 arm64 DMG，将 Everything 拖入「应用程序」。公开版使用 ad-hoc 签名，尚未取得 Apple 公证。首次运行与升级后的权限核对见使用手册。下载 DMG、源码、校验文件后可运行 `shasum -a 256 -c SHA256SUMS`。[安装与权限](USER_GUIDE.md) · [源码与校验文件说明](RESOURCES.md)

**English summary** — Filename-prefix and anchored wildcard searches can jump directly to matching names. Large batches of filesystem updates spend less time holding the index lock. Path-only exports skip metadata reads, and the live CLI uses less memory for large replies. The download supports Apple Silicon Macs on macOS 12 or later. [Benchmarks and test conditions](VALIDATION.md)

## 0.21.15 名称右侧的权限提醒（构建 43）

左侧栏的感叹号移到了「Everything」名称右侧。点它可以重新打开权限说明。从系统设置返回时，应用会重新检查完全磁盘访问权限。[本地文件和隐私](USER_GUIDE.md#本地文件和隐私)

## 0.21.14 完全磁盘访问提醒（构建 42）

首次打开 Everything 时，如果检测到尚未授予完全磁盘访问权限，窗口会说明如何扩大本地搜索范围。选「稍后」即可继续搜索。之后可以点左上角应用图标旁的感叹号再次查看说明。已有索引或设置的用户升级后只看到感叹号。完整工作区和经典窗口都支持这项提醒。[本地文件和隐私](USER_GUIDE.md#本地文件和隐私)

## 0.21.13 本地候选版（构建 41）

首次扫描目录时，应用直接用已检查的路径取得文件名。文件类型搜索复用名称索引已经判断过的扩展名，大范围全选按连续区间处理。通过 `wx live` 读取数千条结果时，应用把 JSON 分批写入本地套接字。导入 EFU 时重复使用每行的解析缓冲。五张随包帮助截图经过无损重压缩。[与 0.21.12 的逐项实测](VALIDATION.md)

## 0.21.12 扩大搜索范围后的首批结果

使用已有索引启动时，可以立即查询其中的文件。多个目录新获授权时先补入下载目录，随后补入其他获准目录。每个目录就绪后，窗口重新执行当前查询。在补建期间，底栏显示「正在更新索引」，已有命中仍可打开。

## 0.21.11 搜索结果区

本机构建恢复原有搜索结果区和底栏布局。较长的查询沿用右上角的小提示。

## 0.21.10 精确名称组合、索引恢复和结果表

- **等结果时有明确提示。** 结果区尚无可显示的文件时会显示「正在搜索…」。查询完成并返回零条结果后显示「没有匹配的文件」。
- **精确名称与类型组合更快。** 148,465 项样本中，`folder: exact:Coding` 的查询 p95 从 0.922 ms 降至 0.030 ms。`file: exact:Coding` 从 1.232 ms 降至 0.024 ms。
- **减少排序和恢复开销。** 中文及全词相关性排序使用紧凑评分。恢复快照时只检查含多个子项的目录顺序，连续填满的索引槽跳过空闲槽扫描。旧快照仍按原格式读写。
- **结果表减少重复路径处理。** 原生结果表和兼容窗口按单元格需要读取文件名或父目录。本机与离线 EFU 的路径格式沿用原有规则。[完整实测与兼容性验收](VALIDATION.md)

**English summary** — Exact file and folder searches are faster, relevance ranking uses less temporary space, and the result pane shows “Searching…” while a new query is pending. [Search recipes](EXAMPLES.md) · [Validation](VALIDATION.md)

<details>
<summary>以前版本 / Previous releases</summary>

## 0.21.9 精确名称、相关性和安装盘

- **精确名称搜索更快。** 在 508,561 项样本上，`exact:entry-0000137.md` 的引擎 p95 从 7.85 毫秒降至 9.54 微秒。`exact:` 直接使用已有索引，旧版快照仍可打开。
- **宽查询更快返回。** 命中 482,758 项的 `entry` 相关性查询，引擎 p95 从 21.80 毫秒降至 12.43 毫秒。单词评分和日期排序使用更紧凑的暂存结构，同分顺序沿用原有规则。
- **安装盘约 4.25 MiB。** 使用 LZMA 压缩，橙色准星图标也进行了无损压缩。
- **打开即可按相关性搜索。** 全新设置默认相关性从高到低。侧栏展开与收起沿用系统动效，文件夹筛选入口只显示图标。

耗时对照基于 M2 Pro 和本地 0.21.8，覆盖查询及排序。验收记录同时列出键入到首屏的端到端数据。 [验收记录](VALIDATION.md) · [设计资料](DESIGN.md)

**For English readers** — 0.21.9 speeds up exact-name queries and broad relevance-ranked searches, defaults new profiles to relevance order, and ships in an approximately 4.25 MiB DMG. Requires Apple Silicon and macOS 12 or later. [Search recipes](EXAMPLES.md) · [Validation](VALIDATION.md)

## 0.21.8 系统图标与侧栏

- 统一启动台和 Dock 的橙色图标主体尺寸。主窗口侧栏使用同源的小图，透明边缘与背景干净衔接。 [图标规格](DESIGN.md)

## 0.21.7 稳定的设置顶栏与更轻的结果加载

- 切换「通用」「索引」「共享」「隐私」时，设置窗口保持统一视口。当前页面可滚动，原生顶栏的位置稳定。
- 原生结果表直接编码分页数据。108,561 项测试索引上，128 行分页 p95 由约 247 µs 降至 72 µs。对照测试逐页核对本机和 EFU 结果。[测试条件](VALIDATION.md)
- 结果区、详情和设置延续系统磨砂，控件跟随 macOS 强调色和降低透明度设置。宽窗口的文件信息从右边滑入，紧凑窗口使用原生弹层。
- 公开页面新增英文快速指南和可粘贴的查询范例。中文界面、应用图标和随包命令行保持一致。[查询范例](EXAMPLES.md)

## 0.21.6 旧系统和文件夹搜索

- macOS 12 和 13 启动原生 AppKit 搜索窗口，支持同一套索引、搜索表达式、相关性排序、EFU 和访达操作。macOS 14 起使用完整的 SwiftUI 工作区。macOS 26 起使用系统液态玻璃。
- 用默认顺序或相关性排序搜索完整名称时，同名文件夹优先，桌面、文稿和下载直属目录排在其他同名文件夹前面。点击搜索框旁的文件夹按钮可收窄类型。
- 桌面、文稿和下载支持单独授权。设置和相关路径的空结果均可发起系统授权。允许后补入获准的目录树，复用已有索引并更新当前搜索。系统托管、云同步和媒体资料库仍适用本机搜索的隐私规则。[使用手册](USER_GUIDE.md)
- 开启完整单词或忽略变音符号时，带斜杠的文件名查询仍按目录层级匹配。
- 图形界面和随包的 `wx` 共用一份搜索库。常见的单条名称记录直接存入内存索引，最近使用的属性排序共享有界缓存。旧快照可按原格式载入。

## 0.21.5 相关性排序

- 「搜索」菜单和工具栏「更多操作」可以启用相关性排序。完整文件名、多个关键词在文件名内命中和连续词组会优先显示。该设置可跨重启保留，也支持本地命令行的 `--sort relevance`。[使用手册](USER_GUIDE.md)

## 0.21.4 本机搜索范围

- macOS 授权后自动补齐本机桌面、文稿、下载与可浏览的本地卷。已有索引可在补建期间继续查询。旧版保存的默认关闭项迁移到新授权流程。
- 在「隐私」中显示各目录的可读、待授权、重定向和缺失状态。启动按权限范围索引，音乐、照片图库、用户资源库与系统托管云盘仍排除。
- 搜索和扫描识别 APFS Data 卷的 Finder 别名。桌面、文稿和下载优先接收变动，打不开的自定义根会明确报错并保留已有索引。[使用手册](USER_GUIDE.md)

从旧版升级后，可在「设置 → 隐私」检查实际搜索范围。需要加入桌面、文稿、下载及其他本地卷时，在系统设置中为 Everything 开启完全磁盘访问，再重新打开应用。首个查询前会过滤旧索引中已排除的路径。[安装与权限步骤](USER_GUIDE.md)

## 0.21.3 中文输入法搜索提示修复

从空搜索框开始打拼音，第一个字母出现时「搜索文件名、路径或表达式…」立即隐藏。选字确认后搜索对应文字，取消组字或点清除回到空框时恢复提示。文件搜索和索引动态筛选共用这个输入控件。

## 0.21.2 本机隐私更新

首次扫描、旧索引迁移、后台属性读取和目录更新共享索引隐私范围。正常启动无需逐个允许系统文件夹。新增「设置 → 隐私」中的本地桌面、文稿与下载选项，默认关闭。升级步骤和系统授权的区别见[使用手册](USER_GUIDE.md)。

## 0.21.1 发行资源

安装包和源码按版本存档，随附同一版本的 SHA-256 校验文件。公开仓库保留从 0.16.0 到本版的可检出源码标签。图标、五张实窗截图和测量数据可以从同一份索引找到。[资源索引](RESOURCES.md)

## 0.21.1 的搜索框与滚动改进

- 修正搜索提示偏高，以及带字的搜索框在焦点移到结果表时上跳。搜索、索引动态、窄窗长表达式与高对比度模式均加入真实窗口的字形验收。
- 从非活动窗口第一次点胶囊留白或文字区即可取得输入焦点。⌘F、Esc、方向键和输入法根据当前编辑器处理，搜索框对辅助功能提供单一提示。焦点描边跟随系统对比度与减少动态设置。
- 文件表在后台准备 1× 和 2× 的访达图标。离线清单使用文件类型图标。快速滚动时按可见范围请求结果页，缓存优先保留当前视口，避免迟到的旧页面挤出正在阅读的文件名。
- 侧栏选区对齐屏幕像素，切换减少动态效果时可立即停住。版本间的测试条件、指标及截图见[界面验收](VALIDATION.md)。

</details>

## 安装、字体和升级

下载 Apple Silicon DMG，将 Everything.app 拖入应用程序，再打开。应用包使用本机 ad-hoc 签名。公开构建读取系统已有的 Smartisan Compact CNS，未安装时使用 macOS 系统字体。本机定制构建可以打包使用者自己提供的字体。两种构建使用相同的包名与版本。

原配置目录空闲时会迁移至 `~/Library/Application Support/local.everything.finder`。运行旧实例时先正常退出以保存索引。使用独立配置时，`--profile` 和 `EVERYTHING_PROFILE` 均可指定位置。macOS 可能要求为新包标识重新授予完全磁盘访问或重新启用登录启动。服务端用户名为 `everything`。

安装只需 DMG。要核对发行文件，可将同一版本的 DMG、源码归档与 `SHA256SUMS` 下载到同一目录，再运行 `shasum -a 256 -c SHA256SUMS`。源码归档对应公开版本标签，Windows 对照范围见兼容性清单。[功能差异](COMPATIBILITY.md) · [使用手册](USER_GUIDE.md) · [界面验收](VALIDATION.md)
