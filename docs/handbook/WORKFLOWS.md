# 从搜索结果到文件操作与个人工作流

[手册目录](README.md) · [任务路线](routes.json)

本章按 1.1.3 的实际行为组织，适合接到「给右键菜单加一个动作」「让书签记住新条件」「修复关闭设置后快捷键失效」这类需求的 Agent。主要代码位于 [EverythingMacNative](../../Sources/EverythingMacNative)。现代工作区和经典窗口的能力不同。窗口与键盘路由见 [原生 Mac 应用](MAC_APP.md)，查询求值见 [搜索引擎](SEARCH.md)，文件变更如何进入索引见 [索引与恢复](INDEX.md)。

## 1　先写清楚动作会改变什么

用一个具体例子推演。用户从结果里选中 `A/report.md`，另一个目录里也有 `B/report.md`。下面几种操作可能都会让第一条从眼前消失，验证方法却完全不同。

| 用户意图 | 实现入口 | 应检查的事实 |
| --- | --- | --- |
| 隐藏一项 | `FileActions.perform("omit")` → `SearchLibrary.omit` → `Model.submit` | 路径进入本配置的隐藏列表，原文件仍在，恢复隐藏后用同一查询可找回 |
| 切换模糊模式 | `MatchOptions`、`setMatchFlag`、`SearchState.fuzzy` | ⌥⌘F 改当前页，`Preferences.defaultFuzzy` 只初始化启动页和新页，打开旧书签按保存的标志恢复 |
| 限制搜索范围 | `SearchState.directory`、`FileCollection`、`matchFlags` | 当前查询条件变化。清除条件后检查原有命中 |
| 排除索引目录 | `Preferences.commit` → `Model.applyPreferences` | 已保存范围与当前有效索引可能暂时不同，检查扫描是否成功 |
| 改名或移动 | `renameExclusive`、`FileBatch.transfer` | 原位置和目标位置的存在性、实际内容、后续索引更新 |
| 移到废纸篓 | `FileActions.runRemoving` → `Model.applyRemovals` | 只有磁盘操作实际成功的路径才能立即从活动索引撤下 |
| 导出列表 | `Model.exportResults` → `cn_export_results` | 新建的清单包含显示代次对应的结果，不包含原文件内容副本 |

复现时先区分活动窗口、磁盘快照与离线清单。`wx search` 读取指定索引，快照可能晚于当前窗口。窗口提交查询时还会传入自己的隐藏记录，展开已保存的宏。跨入口对照应使用相同快照、实际表达式、范围和匹配选项。若仅仅 GUI 看不到某项，先看「搜索记录和书签 → 隐藏结果」及激活的筛选条件，再决定是否追踪底层扫描。

[CatalogActions.swift](../../Sources/EverythingMacNative/CatalogActions.swift) 的 `offlineCatalog` 要求只读模式且快照扩展名是 `efu`。打开任意快照先保存可恢复的上一个索引上下文。EFU 允许复制路径、复制名称和隐藏记录，其他通过 `FileActions.perform` 进入的动作有防护。即使清单写着真实存在的本机绝对路径，也不能据此对磁盘执行操作。一般只读数据库快照与 EFU 的保护条件不同，给新动作加检查时要分别测试。导出时保存面板返回后补扩展名可能指向另一份已有文件，保留二次覆盖确认。

## 2　给右键菜单或快捷键增加动作

从 [ResultsTable.swift](../../Sources/EverythingMacNative/ResultsTable.swift) 的 `ResultsTable.makeNSView`、`Coordinator.menuAction` 和 `ResultsView.fileCommand` 查触发入口。再看 [App.swift](../../Sources/EverythingMacNative/App.swift) 的窗口命令与 [FileActions.swift](../../Sources/EverythingMacNative/FileActions.swift) 的 `perform`。先用现有的「拷贝路径」走完整链路，再扩展新命令。

1. 定义输入语义。是针对当前结果选区、右击目标、动态行传来的显式路径，还是第一项？右击未选中的行会先改选，右击已在多选中的行保留多选。菜单、双击和快捷键尽量进入同一动作分发。不要根据单元格展示的缩略路径拼接目标。
2. `selectionLoading` 为真时，当前点击可能还在引擎队列中。`pendingAction` 允许后一个请求替换前一个。等 `selectionDidLoad` 通知后，在主队列下一轮检查是否已关闭、是否还在文件页，以及 `selectionEpoch`、`indexEpoch`、`generation` 是否仍符合预期。丢弃过期动作比误操作新选区安全。
3. 根据实际需求解析数量。快速查看上限为 1000，Double Commander 取一项，终端优先使用已保留的首个路径。需要完整选择时用 `resolveSelection(limit: 0)`。`selectedPaths` 可能只有样本，大选区不能只遍历它。复制到目录、移到目录和移到废纸篓要折叠已选父目录中的子项，普通的拷贝路径应保留用户明确选中的每一条。
4. 走显式路径分支时，上游已经选好了对象。例如「运行记录」重开某条路径，索引动态从选择的事件取路径。这条分支不会重新解析文件表当前选区。新增破坏性动作要另行考虑目标是否仍存在、是否已经被同名新文件替换。现有代次保护不能证明打开模态面板期间文件从未变化。
5. `copy` 向剪贴板写文件 URL，供访达粘贴。`paths` 与 `names` 写换行分隔的纯文本。离线 Windows 文件名还要处理反斜杠。不要把展示文本当作可靠的文件传输协议，文件名本身就可能含换行。测试用 `NSPasteboard.withUniqueName()` 保护用户剪贴板。

### 经典窗口从菜单到磁盘

[ClassicApplication](../../Sources/EverythingMacNative/ClassicApplication.swift) 负责选区、代次与菜单，[ClassicFileActions](../../Sources/EverythingMacNative/ClassicFileActions.swift) 执行已解析的命令。两处都要检查离线模式，EFU 只允许拷贝名称或路径文本。修改菜单时，用下面的次序从实际点击追踪到磁盘动作。

1. `tableViewSelectionDidChange` 增加 `selectionEpoch`，向 `cn_select` 发送选中行的半开区间。在少量条目已经全部缓存时可以附加路径回退。只有引擎确认的数量一致，且显示代次、选区都没变化，才记录 `confirmedEpoch`。
2. `menuWillOpen` 记住菜单弹出时的选区。`contextCommand` 拒绝处理已过期的菜单动作。`openSelected` 在没有有效选区时还可能选第一行。这个便利行为只适合打开命令，不要移植到删除、移动或重命名。
3. `perform` 先经 `ClassicFileActions.allows` 判断单选、多选和离线限制。单项改名、显示简介和终端命令要求只选一项。普通文件操作一次最多 4,096 项，快速查看取前 1,000 项。更改上限时需同时检查预览和拖拽入口。
4. `resolve` 在串行队列重新解析原选区，按需调用 `cn_selection_top_paths` 去掉已选父目录中的子项。对拷贝到、移动、改名和废纸篓，弹窗返回后重新核对代次、选区与路径，再执行确认过的命令。路径和选择保护不能证明外部进程未在系统调用前替换对象。
5. `canDrag` 只允许本地文件。目标都已缓存时由表格逐项提供文件 URL。选区跨过被回收的页面时，先异步取得完整路径，再确认鼠标仍按下才开始拖出。对外拖拽向系统声明拷贝操作。测试时向访达拖出跨页选区，再点一次离线清单的同名行，分别核对目标文件、保留的源文件和离线守卫。

## 3　磁盘写操作按失败方式设计验收

### 单项改名和批量改名

`FileActions.rename` 在模态循环里选中去掉扩展名的部分。`NSRange` 使用 UTF-16 长度，给含 emoji、组合字符的文件名补测试。`renameExclusive` 拒绝空名、点、双点、斜杠和空字符，在原父目录生成目标，用 `renamex_np` 的 `RENAME_EXCL` 阻止覆盖。目标可能在用户预览后才出现，因此不能把最后一步替换成单纯的存在性预检查。

[FileBatch.swift](../../Sources/EverythingMacNative/FileBatch.swift) 把计划和执行分开。`plan` 的普通模式分别转义查找模式与替换模板，正则模式允许捕获组。它跳过未变化的名称，检查同一目标重复和待改名项目的已选祖先。`BatchRenameView` 列出前 80 条预览，显示的总数和应用的计划覆盖全部变更。`apply` 遇错会倒序尝试还原已完成项，如果还原也失败，错误文案列出需手动处理的路径。整批没有文件系统事务保证。

**冲突复现。** 按顺序准备 `old01.md`、`old02.md` 与已存在的 `new02.md`，内容分别设为 `first`、`second` 和 `preserve`。计划只输入前两个路径，正则 `^old(.*)$` 替换为 `new$1`。第二项应失败，第一项应回到原处，第三个文件的内容必须保持 `preserve`。只看错误弹窗无法证明回退正确。现成例子在 [WorkspaceCheck.swift](../../Sources/EverythingMacNative/WorkspaceCheck.swift)。

### 拷贝、移动和废纸篓

`FileBatch.transfer` 先解析符号链接并规范化源和目的目录，拒绝目标位于源本身或其子树内，再按顺序调用 `FileManager.copyItem` 或 `moveItem`。中途冲突会停止，前面已完成的项留在目标目录。故障测试要核对两边的内容，重试只处理未完成项。`chooseTransfer` 用目录选择面板，用户取消时不得执行计划。

打开或移到废纸篓的数量**超过 50** 才触发内置大批量确认。废纸篓按顶层项计数，一个目录里有数万个文件也可能只算一项。`resolveTopSelection` 可以先获得计数，用户接受后再取完整路径。确认窗口会运行嵌套事件循环，返回后仍需检查选择是否变化。测试加入 50 和 51 两个边界、父子同时选中以及确认期间改选的情形。

移到废纸篓逐条执行，某项失败仍继续后面的项。`runRemoving` 汇总成功路径和错误，先应用已成功的移除，再呈现部分失败。`Model.applyRemovals` 通过 `cn_remove_paths` 更新引擎，按结果选择后台刷新、轮询或自动重扫。它本身不负责磁盘删除。普通 `run` 成功时通过轮询等候实际变更，不能看到某行还在就再次执行改名或移动。

测试优先通过构造 `FileActions` 注入 `trashItem`、`confirmLarge` 和临时剪贴板。让替身把合成文件搬到测试根外的回收目录，故意让中间一项抛错，检查「成功、失败、成功」三份内容与后续索引。只记录调用却不移动文件会留下与索引矛盾的磁盘状态，不能据此验证实时回放。[LiveCheck.swift](../../Sources/EverythingMacNative/LiveCheck.swift) 的部分场景确实会调用系统废纸篓，选用前逐项核对夹具和恢复条件。

## 4　把搜索保存成书签和宏

[SearchLibrary.swift](../../Sources/EverythingMacNative/SearchLibrary.swift) 的 `SearchState` 保存查询、限定目录、区分大小写、可选的集合及匹配位。全部文件和零匹配位在 `currentSearchState` 中规范为 `nil`。排序、表格列宽、当前选区另有归属。新增条件时先明确书签和历史是否应记住它，再检查编码、旧数据解码、相等比较、`isEmpty`、`detail`、`restoreSearch` 和提交参数。仅把开关加到工具栏会让恢复后的结果与用户保存时不同。

- `SearchLibrary.save` 去掉名称两端空白并忽略大小写判重。编辑按 UUID 更新。用户点「保存当前搜索」时就捕获状态，编辑名称期间要保留原状态。「用当前搜索更新」则明确替换内容。编辑已有记录传 `alias: nil` 会保留原别名，传空字符串会移除别名。
- 新宏名称规范成小写，以字母开头，最多 48 个字符，只允许指定的 ASCII 字母、数字、短横线和下划线。显式设置非空别名时要求关闭区分大小写及额外匹配位。检查「用当前搜索更新」覆盖已有宏时，注意这条路径不传新别名。若调整约束，两条更新路径都要覆盖。
- [LibraryTools.swift](../../Sources/EverythingMacNative/LibraryTools.swift) 的 `expandedQuery` 只展开引号外、以冒号结尾的完整宏词。它递归展开查询并组合集合条件及 `infolder:` 范围，以括号保护表达式优先级。空组合回退到 `*`，沿路径检查重复别名，并在递归入口限制 `seen.count < 16`。正则匹配位 `4` 开启时 `Model.submit` 跳过宏展开。
- 在合成夹具上把 `ext:swift` 保存为宏 `codefiles`。检查 `codefiles:` 的命中、`"codefiles:"` 原样保留、`codefiles: | ext:md` 的组合结果。为库级检查再加入两条互相引用的宏，确认报错且不会把失败查询记入最近记录。排查 CLI 差异时用展开后的表达式作对照。

## 5　历史、标签和偏好的持久化各有时机

| 数据 | 保存范围 | 常见回归 |
| --- | --- | --- |
| `recent` | 最近 100 个去重的非空搜索状态 | 输入一半就入库，清空后迟到的任务又写回来 |
| `saved` | 书签和可选宏 | 重命名生成重复条目，旧文件缺字段后整库不可读 |
| `runs` | 按路径累计成功打开次数与最近时间，最多 10000 条 | 失败的打开也计数，清搜索历史时误清运行记录 |
| `omitted` | 去重排序的隐藏路径 | 恢复后没有重新提交当前查询 |
| `QueryTab` | 当前会话中每个标签的状态、前进和后退栈 | 浏览历史改写全局顺序，切标签覆盖另一个标签 |
| `preferences.json` | 应用选项、排序、列、根目录等 | 草稿提交覆盖已即时保存的项，保存失败却显示生效 |

`recordSuccessfulSearch` 只由成功的前台查询触发。普通输入按距离 `inputAt` 约两秒的剩余时间安排记录，执行时再核对状态和成功票号。`rememberQuery` 可在 Return 或进入结果时立即记录已有成功状态，尚未成功时登记请求。清空或删除当前历史通过 `willRemoveHistory` 调用 `suppressHistoryRecording`。验收时在定时任务触发前清空，超过两秒后再看，并触发一次后台刷新。记录仍应保持为空。

[SearchTabs.swift](../../Sources/EverythingMacNative/SearchTabs.swift) 的 `keepNavigation` 在输入新状态时清空前进栈，后退栈有 100 项保护。切换标签、前进后退、⌥↑ 和 ⌥↓ 浏览调用 `restoreSearch(record: false)`，保持最近搜索顺序。直接从书签或资料库条目恢复则使用默认的记录策略。验证两个标签时让查询相同而限定目录不同，比只改文字更能暴露遗漏的字段。

`search-library.json` 当前文档版本为 1。队列按顺序原子写入，第一次写入失败后停止后续写入，避免掩盖错误。`flush` 可在测试重新读取前等待排队的保存。正常退出时模型取消尚在等候的历史任务，并安排刷新已排队的库写入。损坏或版本不受支持时库会保留原件并禁写。`Preferences` 对不可读配置另走 `setAside` 和可写性判断，通用项用 `update` 失败回退，索引草稿由 `commit` 提交。验证迁移只用临时副本，比较失败前后的原文件字节。

## 6　快捷键、访达服务和网址入口

[ActivationShortcut.swift](../../Sources/EverythingMacNative/ActivationShortcut.swift) 的标准组合为 ⇧⌘Space。`ActivationShortcut.isValid` 要求包含 Command、Control 或 Option，不能只按 Shift。持久化的是键码和修饰位，显示名称会参考当前键盘布局。`ShortcutRecorder` 仅在设置窗口接收录制按键，Esc 取消。关闭窗口、切页和结束录制后都要检查搜索输入没有被监听器截走。

`Preferences.setShortcut` 经 `applyShortcut` 连接 `ActivationShortcutManager.apply`。新组合先尝试注册，再保存偏好，成功才注销旧组合。保存失败撤销新注册，旧组合继续生效。用注入的注册与注销闭包模拟冲突，分别确认「注册失败」「保存失败」「关闭快捷键」后的有效引用和磁盘值。普通测试配置可关闭全局快捷键，避免与已安装实例竞争。

[Info.plist](../../Resources/Info.plist) 声明 URL scheme 和 `NSServices`。[SystemIntegration.swift](../../Sources/EverythingMacNative/SystemIntegration.swift) 的现代入口只取应用打开列表首个 URL。`everything://search?q=report` 会恢复文件搜索，`folder` 提供目录表达式。`searchFromFinder` 接受 `public.file-url`，取首个对象，目录用自身，文件用父目录。先用 `Model.quoted` 处理查询语法，再由 `URLComponents` 与 `URLQueryItem` 负责网址编码。用含空格、中文、`&` 和 `#` 的目录验证两层转义。外部输入只能按已有搜索及清单语义解释，不能从查询参数直接执行文件操作。

现代分支在模型未就绪且满足窗口缺失、扫描中、加载中任一条件时使用单个 `pendingURL`，多次请求可能覆盖前一个。经典分支循环处理 URL，接受 `q` 或 `query` 并设置字段，未实现现代 `folder` 恢复，且打开 EFU 要求已就绪。验证时优先在隔离模型中调用 `route` 或用命名剪贴板调用 `searchFromFinder`。直接在系统里打开网址可能命中另一份已安装应用，需要另行核对路径和进程。

## 7　用最小测试验证本次改动

在 macOS 14 及以上的已登录图形会话里，从仓库根目录执行。下面只检查选区与复制，测试自行建立临时文件并修改其中的样本，不需要真实索引。不要把测试根换成个人资料目录。

```sh
app="$PWD/build/Everything.app"
lab=$(mktemp -d /private/tmp/everything-actions.XXXXXXXX)
open -n -W "$app" --args --profile "$lab/profile" --selection-check "$lab/selection.json"
python3 - "$lab/selection.json" <<'PY'
import json, sys
from pathlib import Path
r = json.loads(Path(sys.argv[1]).read_text())
assert r["error"] is None and r["completedUpdates"] == 7, r
assert r["observedSelectionGaps"] == r["observedSelectionCountGaps"] == 0, r
assert r["watchedSamples"] > 0 and len(r["copyChecks"]) == 5, r
print(*r["copyChecks"], sep="\n")
PY
```

[SelectionCheck.swift](../../Sources/EverythingMacNative/SelectionCheck.swift) 覆盖插入、原地更新、删除、刷新中的新点击和等待期间更换选择。它使用独立剪贴板。修改书签、快捷键或偏好时改选 `--feature-check`，修改批量改名和宏展开时选 `--ui-check`，夹具、命令和输出断言见 [Mac 验收步骤](MAC_APP.md)。这几组各有覆盖边界。若新增工作流没有现成断言，优先在对应检查中补一个能失败的例子，并在交接中写明实际磁盘结果、界面结果、是否重开验证及仍未覆盖的系统入口。
