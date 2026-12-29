# 文件索引、权限与恢复

[手册目录](README.md) · [任务路线](routes.json)

[开发入口](../AGENT_GUIDE.md) · [用户可见的搜索范围](../USER_GUIDE.md#本地文件和隐私) · [工程设计](../ENGINEERING.md) · [验收记录](../VALIDATION.md)

一条文件名能出现在结果里，至少要满足三个条件。当前进程允许访问该路径，树中存在对应的可见节点，调用方查的是包含这次变化的那份索引。排查漏搜时，先收集这三项的证据。比如某人刚给桌面授权，旧的磁盘快照没有 `Desktop/Coding`，活动窗口却已经能查到，这两件事完全可以同时成立。

本章按维护任务组织。只需弄清一个问题时，从下表直接跳转。

| 现在要做的事 | 从哪里开始 |
| --- | --- |
| 确认读到哪份数据、避免动到用户索引 | [入口与写者](#入口与写者) |
| 新增一种目录或调整默认可搜范围 | [授权与路径边界](#授权与路径边界) |
| 修复计数、目录层级、重名或元数据 | [建树和名称所有权](#建树和名称所有权) |
| 追踪行号、槽位重用、替换后的选区 | [身份和选区](#身份和选区) |
| 处理 Windows 清单、缺值、虚拟祖先 | [离线文件清单](#离线文件清单) |
| 升级磁盘格式、解释损坏和只读打开 | [快照的读取和提交](#快照的读取和提交) |
| 授权后仍缺目录、下次打开又在补建 | [权限变化与增量补建](#权限变化与增量补建) |
| 重命名没有同步、离线修改没有补齐 | [后台观察和离线对账](#后台观察和离线对账) |
| 改事件合并、处理卡盘和游标 | [变更应用和保存边界](#变更应用和保存边界) |
| 取消、失败、换库后恢复，或定位用户报告 | [失败处置与故障追踪](#失败处置与故障追踪) |
| 为本次修改选择最短的有效验证 | [隔离验收](#隔离验收) |

## 入口与写者

先给一次复现记下四个值。用合成数据记录 **配置目录、索引文件、扫描根、读取入口**。配置目录放偏好、索引、书签、授权记录和进程间通信文件。扫描根决定树从哪里开始。两者放在相互独立的目录下，可以避免把测试自己的输出再扫进去。

| 入口 | 读取对象 | 能改变什么 |
| --- | --- | --- |
| 普通 GUI 启动 | 当前配置的 `everything-mac.db`，也可能首次建树 | 可以补建、观察、替换、保存 |
| 现代 GUI 从菜单打开外部快照或 EFU | 指定文件 | `openSnapshot` 开启只读模式。读失败时不应拿它当作需要重建的本机根 |
| `wx --index 路径 search 查询` | 命令启动时磁盘上的快照或清单 | 进程内恢复和查询，不会把升级过的树写回 |
| `wx scan 根` | 从指定目录建立新快照 | 成功后写到所选索引，已有同名目标会被替换 |
| `wx watch [根]` | 有库时载入，无库时需要根 | 持有写锁并轮询。已有库的根或显式给出的排除规则不符时拒绝启动 |
| `wx live 查询` | 当前配置的 `search.sock` 所连接的活动实例 | 发请求读活动引擎。用 `EVERYTHING_PROFILE` 选实例，给这个命令传 `--index` 不能改套接字目标 |

对应入口见 [AppProfile 和 IndexLocation](../../Sources/EverythingMacNative/IndexLocation.swift)、[CLI 分发](../../bridge/src/cli.rs)、[无界面写者](../../bridge/src/bin/monitor/mod.rs) 和 [本地套接字](../../bridge/src/ipc.rs)。GUI 配置路径优先取 `--profile`，其次是 `EVERYTHING_PROFILE` 和兼容旧环境变量。没有覆盖时，默认在用户的 `Library/Application Support/local.everything.finder`。**仅设置独立配置目录仍可能触发全盘扫描**。正常启动测试还要预先把合成根写进该配置的 `preferences.json`，或用末节提供的脚本。

现代窗口单独传入 `--index` 只指定输入文件，仍可能按活动配置注册观察和保存检查点。只读试验请同时传 `--profile "$lab/profile" --snapshot --index "$lab/visual.db"`。经典窗口对显式 `--index` 调用 `openIndex(file, readOnly: true)`，正常启动仍应指定隔离配置。命令行 `wx scan` 和 `wx search` 即使已给出 `--index` 也会按配置初始化范围。下文隔离脚本设置了单独的 `EVERYTHING_PROFILE` 并关闭自动加入个人目录。

### 两次迁移和两层锁

1. [default_directory](../../bridge/src/profile.rs) 优先使用已存在的新目录。只找到旧目录时，尝试以非阻塞排他锁取得旧 `instance.lock`，再整体改名。运行中的旧实例持锁时继续使用旧目录，这样客户端还能找到它的套接字。两个目录同时存在时不会自动合并。
2. 应用拿到实例锁后，`IndexLocation.migrate` 只在新文件缺失、旧 `cardinal.db` 存在时改名。只读排查用 `existingIndex` 选择现有文件。配置目录迁移、库文件改名、快照格式升级各有触发条件，避免将它们合成一次无条件写入。
3. [完整工作区](../../Sources/EverythingMacNative/App.swift) 和 [经典窗口](../../Sources/EverythingMacNative/ClassicApplication.swift) 持有配置的 `instance.lock`。CLI 的 `monitor::writer` 对同一配置目录下的标准数据库使用相同锁，对其他路径用文件名追加 `.lock`。无界面观察只有使用标准库时才会启动本地查询接口。
4. [cn_checkpoint](../../bridge/src/live.rs) 写入时还对 `path.with_extension("lock")` 取短期排他锁。举例，`test.db` 对应的临时保存锁为 `test.lock`，CLI 自定义目标的写者锁为 `test.db.lock`。锁文件留在磁盘上很正常，是否被占用取决于打开的文件描述符及其锁。不要通过删除锁文件来解决冲突，另一个进程可能仍锁着原 inode。

## 授权与路径边界

### 把三个问题分别回答

**有没有看过提示？** 看 [FullDiskAccessReminder](../../Sources/EverythingMacNative/FullDiskAccessReminder.swift) 的引导状态。首次引导标记只影响用户是否需要再次看到说明。它不授予权限，不能作为是否允许打开目录的依据。

**当前进程能否访问？** [search-cache 的进程初始化](../../engine/search-cache/src/lib.rs) 通过 `configure_local_folders_with_grants` 构造初始范围。真实登录主目录通过 [wx_is_login_home](../../engine/search-cache/src/mac_properties.c) 对照有效用户的主目录。对真实账户，完全磁盘访问探测尝试只打开废纸篓目录并立即关闭，不列出条目。独立探测 `full_disk_access_status` 返回 1 表示打开成功，0 对应 `EPERM`，其余无法判断为 -1。不存在的目录、普通 Unix 权限错误或测试用主目录都不能证明系统拒绝。这个信号也无法替代每个目标目录的实际检查。

**当前索引覆盖到哪里？** 查进程策略、扫描根、排除规则和快照所记的已完成范围。即使系统允许读取，产品仍主动排除某些位置。即使某个文件夹已通过检查，也可能还在补建队列里。

[PersonalFolderAccess](../../Sources/EverythingMacNative/PersonalFolderAccess.swift) 以当前代码签名唯一哈希核对 `local-folder-access.json`，把 Desktop、Documents、Downloads、Movies、Music、Pictures 依次映射到掩码的第 0–5 位。新增的三位追加在末尾，保留旧目录的编号。顺序与 Rust 的 `PERSONAL_FOLDERS` 一致。重签后旧记录可能失效，重新选择要搜索的目录即可。不要把这份 JSON 当作 macOS 授权数据库，也不要往里手填新签名。

- 本地范围开关关闭时，六个标准文件夹状态为 `off`。真实账户没有全盘许可且缺少相应位时返回 `permission`，跳过对应位置的探测。
- 具备检查条件时，`wx_personal_folder_status` 先核对目录本身。链接、非目录、无本地数据标记、非本地挂载、文件提供者或云同步标记会阻止直接加入。再看系统的云端属性，最后用不跟随链接的目录打开验证。返回值 0、1、2、其他分别对应 `available`、`missing`、`redirected`、`unreadable`。
- 测试账户若明确判定与登录主目录不同，允许检查合成的标准目录。这解释了为何临时主目录里的桌面能被测试读取，却不能拿这条结果证明真实账户已授予完全磁盘访问。
- GUI 有签名绑定的单目录记录。独立的 `wx search`、`wx scan` 和 `wx watch` 使用自身进程的初始化条件，CLI 读取本地范围偏好，调用不带 GUI 授权位的 `configure_local_folders`。比较结果时先核对这层差异。要看 GUI 当前允许的活动数据，走同配置的 `wx live`。

### 路径进入系统前的检查顺序

[privacy.rs](../../engine/fswalk/src/privacy.rs) 把进程策略放在 `OnceLock`。在第一次建树、恢复库或启动观察前初始化。活动进程可通过 `allow_personal` 追加当前主目录的标准文件夹。反复调用初始化函数不会替换已安装的全局策略，验证撤销、账户切换和冷启动必须换进程。

| 调用位置 | 应用的检查 | 为什么在这里检查 |
| --- | --- | --- |
| 用户选择的扫描根 | `scan_root` → `resolve_scope` → 尝试 `read_dir` | 根不可读要报错，避免用一个无子项的假根覆盖上一份可用库 |
| 收到任意路径、事件、历史根 | `Privacy::blocks` | 路径的任意祖先都可能构成隐私边界 |
| 已验证父目录，正在枚举直接子项 | `blocks_entry` | 先用名字分类，再请求该子项的类型和属性。这个优化依赖父链已经通过 |
| 观察目录、增量扫描和授权候选 | 再检查挂载、范围、排除模式以及相应的重定向条件 | 卷可能刚被弹出，队列中的普通目录也可能被替换为链接 |

`finder_path` 用系统 firmlink 表处理可映射的 Data 卷别名，还把 `/tmp`、`/var`、`/etc` 折回 `/private`。不能直接从所有路径剥去 `/System/Volumes/Data`，有些路径没有访达对应项。`resolve_scope` 逐级检查，遇到符号链接时拼回剩下的路径，从新目标重新分类，最多尝试 40 轮。扫描目录内容时，普通符号链接作为条目保留，不递归进入目标。显式根的解析和树内链接的处理因此有不同结果。

隐私判定看路径上下文。以下用虚构账户 `example` 说明，仅讨论分类，不要求创建这些目录。

| 路径 | 判断 |
| --- | --- |
| `/Users/example/Music/track.wav` | 允许「音乐」后，按普通文件继续检查 |
| `/Users/example/Music/Music/Media/track.wav` | 默认由音乐应用管理，跳过 |
| `/Users/example/Music/Recordings/Music/track.wav` | 保留名称出现在普通子目录中，仍按普通文件检查 |
| `/Users/example/Movies/TV Projects/clip.mov` | 允许「影片」后可搜。同级的 `TV` 才是保留位置 |
| `/Users/example/Pictures/Coast/海岸.heic` | 允许「图片」后可搜，另查是否有用户自定义忽略项 |
| `/Applications/Example.app` | 索引应用本身，跳过包内的 `Contents` 等路径 |
| `/Users/example/MusicProjects/track.wav` | 普通项目文件，可继续检查其他规则 |
| `/Users/example/Projects/Documents/readme` | 项目内同名文件夹，不触发主目录的文稿边界 |
| `/Users/example/Desktop/Family.photoslibrary/db` | 即便桌面已加入，图库包仍被排除 |
| `/Users/Shared/Documents/plan` | Shared 不按普通用户主目录分类 |
| `/Volumes/Archive/Users/example/Library/a` | 挂载卷上的用户资源库仍受保护 |
| `/private/var/folders/…` | 从外层扫描时跳过，显式把根选在这棵临时树中另行判断 |

1.1.4 的默认保留位置按主目录下完整的两层组件判断，包括 `Music/Music`、`Music/iTunes`、`Movies/TV`、`Movies/iMovie Events`、`Movies/iMovie Projects` 及 `Pictures` 下的 `Photo Booth Library`、`iPhoto Library` 和 `Aperture Library`。系统媒体资料库还按后缀识别，例如 `.photoslibrary` 和 `.musiclibrary`。应用包要验证两件事，分别是包名在结果中可见、包内路径未被收录。把包内目录直接设为扫描根、添加包含规则、恢复旧快照和接到深层事件时也要守住边界。

对新路径规则写正反例，至少包括名称大小写变化、同前缀兄弟、挂载卷别名、嵌套同名目录、链接到被排除目录以及旧快照曾经收录该路径。只在搜索结果里隐藏条目无法阻止前面读过属性、图标或子项。

### 包含、忽略、挂载和模式

[should_ignore_path](../../engine/fswalk/src/lib.rs) 按路径组件比较，最深的前缀生效，包含与忽略同深度时保留。包含目标的严格祖先需允许继续向下走。设忽略 `/work`，包含 `/work/keep`，再忽略 `/work/keep/tmp`。扫描能穿过 `/work` 进入 `keep`，跳过 `/work/other` 和 `keep/tmp`。`/workshop` 是相邻目录，与这些规则无关。

[Exclusions::compile](../../engine/fswalk/src/exclusions.rs) 单独编译区分大小写的相对 glob。不含斜杠的模式按名称比，含斜杠的按相对根路径比，尾部斜杠表示仅目录，`cache/**` 还会剪掉 `cache` 本身。绝对路径、以 `~` 开头或含 `..` 组件的模式会报出行号。显式包含仍要经过隐私和 glob 检查。对已删除的子项用 `is_excluded` 检查父链，不能依赖已消失的目标提供类型。

[mounts.rs](../../engine/search-cache/src/mounts.rs) 通过 `getfsstat(MNT_NOWAIT)` 读取挂载表，排除根文件系统和启动盘数据设备。自动纳入可浏览本地卷要求策略允许、具备本地卷标记、没有禁止浏览标记且设备来源以 `/dev/disk` 开头。[OtherVolumes](../../engine/fswalk/src/volumes.rs) 区分整卷跳过和只通向指定子目录两类。显式选了某个外卷下的工程目录，无需连同整卷导入。全盘根下 `needs_volume_access` 还会处理挂载表读取之后刚出现的 `/Volumes` 后代。

## 建树和名称所有权

### 扫描的两段工作

从 [Engine.scan](../../Sources/EverythingMacNative/Engine.swift) 进入 [cn_scan](../../bridge/src/live.rs)。先确认根与显式包含、忽略路径为绝对路径，预检排除模式，再把可能阻塞的根检查和遍历交给工作线程。GUI 扫描会规范化范围并追加 Data 卷忽略项。CLI 的 `wx scan` 直接创建 `WalkData`，只有根和排除模式，比较之前确认两者实际配置一致。

以下为简化的数据流，省略取消和错误返回。

```text
scan_root → WalkData(root, ignores, includes, need_metadata=false)
          + exclusions + volumes
SearchCache::walk_fs_with_walk_data
  记录 current_event_id 和 event_history_id
  walk_it
    walk_it_without_root_chain → 并行枚举 → 每层按名称排列
    补上从 / 到扫描根的祖先
  construct_node_slab → 父项先写入，递归写孩子，收集同名节点
  NameIndex::from_path_order → 按名称组织按路径排列的节点列表
  FileNodes + SearchCache::new → 计算严格祖先、当前覆盖和实例号
```

[遍历器](../../engine/fswalk/src/lib.rs) 用临时 `Node` 树承接并行枚举。文件与目录计数器用来汇报进度和预留容量。单个不可读目录可能保留为空目录，某些不能取得条目类型的项会被略过。底层 `walk_it_without_root_chain` 对不存在或不可访问的普通根仍可能构造缺元数据的节点，所以公开入口要保留显式根预检。取消时也要丢弃未完成的临时树。

[construct_node_slab](../../engine/search-cache/src/cache.rs) 先写父再写子，将节点存入 [ThinSlab](../../engine/search-cache/src/slab.rs)。子列表按名称排列，深度优先的前序遍历自然给出按路径组件排列的记录。[FileNodes::node_path](../../engine/search-cache/src/file_nodes.rs) 回溯父链后逆序拼接，比较路径可用 `path_chain` 和 `cmp_chains`，不用为每个节点长期保存完整绝对路径。

例如扫描根 `/lab/project`，里面只有 `a/note.txt` 和 `b/note.txt`。树包含 `/`、`lab`、`project`、两个目录、两个文件，共七个节点。严格祖先 `/` 和 `lab` 只参与还原路径，`get_total_files()` 为五，扫描根自身计入结果。名称 `note.txt` 只需一份名字，对应两个节点。若空查询返回七项，先查 `compute_strict_ancestors` 和 `is_in_scope`。若删除其中一个文件后另一个也消失，检查同名列表的删除顺序。

### 三种顺序和一条内存约束

- 文件夹的 `children` 按本层名称排序，`child_named` 可做二分查找。恢复旧库时 `sort_children` 补齐顺序。
- [NameMap](../../engine/search-cache/src/name_map.rs) 把不同名称按键组织成有序块，每块目标上限 256 项。增量插入和删除涉及分裂或合并。加速查找的字节对位图可按需生成，不进入快照。
- [SortedSlabIndices](../../engine/search-cache/src/name_index.rs) 表示一个名字下的路径顺序。单项内联，多项使用 `ThinVec`。**槽位数字的大小没有路径排序语义**。运行时插入节点后要维持按路径的顺序。
- [NameAndParent](../../engine/search-cache/src/slab_node.rs) 直接持有名称字节的地址和长度。[Names](../../engine/search-cache/src/names.rs) 在构造和解码期间归并同名字符串，名称键最终由索引持有。代码里的 `&'static str` 依靠这套所有权约束，不能缓存到索引销毁之后。跨线程或异步任务需要随任务持有的路径或字符串。

改删除流程先看 [remove_nodes](../../engine/search-cache/src/changes.rs)。它趁父链仍可读，按名字成组移除节点引用，记录哪些名称已无人使用。随后释放槽位、更新排序缓存、推进槽位代次，最后才释放空名称键。提前释放父节点的名字会影响其子项的路径比较。把名称表做成独立副本时也要同步重建指针，浅拷贝节点不足以维持所有权。

### 名称就绪和属性就绪

初扫默认先拿名称。目录通常已读属性，文件可处于 `State::None`。确定无法访问用 `State::Unaccessible`，若目录类型已知可用 `unaccessible_dir()` 保留文件夹提示。正常元数据用 `State::Some`。三者都需要在序列化、筛选和补读中保持区别。有效的零字节文件仍然有大小值。

[NodeMetadata](../../engine/fswalk/src/lib.rs) 的逻辑大小取文件长度，分配大小按块数乘 512 计算。这里名为 `ctime` 的字段来自 `created()`，表示创建时间。压缩结构用非零 32 位 Unix 秒表示有效时间，缺失、零值或装不下的时间不能凭空显示为 1970 年。更改这些字段时，先用稀疏文件和缺日期记录验证，普通小文件经常掩盖两种大小的差别。

[metadata::start](../../bridge/src/metadata.rs) 在本机库注册 `cn_watch` 时启动，即使当时传入 `enabled = false` 也会进入这条路径。暂停实时观察不等于停止属性补齐。当前独立线程池使用 2 到 4 个工作线程，每批最多 256 个 ID。加锁取任务和身份，释放锁再读文件系统，重新加锁写回。工作线程仅弱引用引擎。`store_indexed_metadata` 再确认节点身份仍有效且属性仍为空，避免把迟到的结果覆盖到新节点或覆盖已经更新的属性。

## 身份和选区

维护索引时，先说明一个数字在什么范围内有效。

| 值 | 能回答的问题 | 失效条件 |
| --- | --- | --- |
| 结果行号 | 当前查询第几项 | 重排、换查询、重新提交后都可能改变 |
| 结果 `generation` | 分页或选区请求针对哪一次结果 | 结果更换、结构变化清掉当前代次 |
| `SlabIndex` | 现在去哪个槽位找节点 | 节点删除后，原槽可以被另一个名字重用 |
| `NodeIdentity` | 当前树里该槽位还是原来的那一代吗 | 槽位释放后代次改变。跨树还要比较 `SearchCache::instance()` |
| 绝对路径 | 当前树里这个位置对应谁 | 移动、重命名、路径被同名新文件占用 |
| 磁盘事件 ID | 记录的变更处理到了哪里 | 依赖卷的事件历史，与结果代次和文件身份无关 |

`SlotGenerations` 按 1024 个槽位一页，未发生移除的页无需提前全分配。设原结果第 3 行引用槽 41 的第 0 代。删除它再插入文件，槽 41 可能已经是第 1 代。迟到的日期回调、分段变更和选择动作都要走 `is_current` 检查。若发生全库替换，即便新树也刚好有槽 41 第 0 代，实例号不同，同样不能直接用。

[cn_select、resolve_selected 和 cn_transfer_selection](../../bridge/src/live.rs) 给出了三条边界。

1. `cn_select` 先解析区间和路径 JSON，取得引擎锁后清空旧选区。同一代次下，排序并合并半开行区间，按结果数组保存节点身份。代次不同时，缓存路径参数为 JSON `null` 才直接返回 `stale`。若传入数组，桥接层只收下仍能解析且不重复的节点，即使只找到部分或零项，也可能返回 `ok`。[Swift 的 selectionChanged](../../Sources/EverythingMacNative/LiveModel.swift) 只在选区不超过 1024 项且路径全部已缓存时提供数组。要求完整选区的调用者还须核对 `selection_count`，不能只看状态或样本。参数解析报错时旧选区可能还在，不能继续执行待处理动作。
2. 返回的 `paths` 样本最多 128 条。小选区可保留路径作为后备，当前阈值 `PATH_FALLBACK_LIMIT` 为 4096。动作执行时用 `cn_selection_paths` 重新解析，移入废纸篓前用 `cn_selection_top_paths` 去掉已选父目录包含的后代。无法解析全部目标时让用户重新选择。
3. 重扫跨引擎传递选区时，先在旧树还原路径，再只保留新树能找到的节点。未能锁定失效旧树时允许以空选区切换。路径回退只证明该位置目前可解析，同名替换后未必仍是原来的物理文件。新功能若依赖物理文件身份，要另行设计操作时的核对，不能给槽号或路径附加这种保证。

## 离线文件清单

[SearchCache::open_catalog](../../engine/search-cache/src/file_list.rs) 为 EFU 构造虚拟树。GUI 桥接层和 CLI 都按扩展名分流，大小写不敏感。清单是输入数据，不能把某行写着的路径当成用户要求打开或扫描的本机根。

```csv
Filename,Size,Date Modified,Date Created,Attributes
"D:\Lab\note,1.txt",7,133000000000000000,,32
"D:\Lab\note,1.txt",9,133000000000000001,,32
D:\Lab\Empty\,,,,16
```

读这个例子时，按以下顺序推演。

1. 表头去除开头的 BOM、修剪空白并按 ASCII 忽略大小写。只有 `Filename` 必填，文件名为空的行跳过。其他标准列可以缺失。CSV 解析器处理引号、逗号和不同列数。非空数字或日期无法解析时返回错误，避免把损坏值变成有效的零。
2. `virtual_path` 保留以 `/` 起始的路径。其他输入先把反斜杠转成斜杠。盘符、双斜杠开头的共享路径和带 `://` 的输入从虚拟根组织，普通相对路径以 EFU 所在目录为基准。`..` 退到虚拟父项，不能退过树根。原始写法单独保存在 `CatalogEntry.filename`。
3. 父节点 ID 与当前分量共同确定子项。不同目录中的 `note,1.txt` 是不同节点，同一虚拟路径再次出现会更新原来的记录。上例最终有两条真实记录，文件大小为 9，另有一个空目录。`D:` 与 `Lab` 没有自己的输入行，作为虚拟祖先参加路径匹配，不单独进入总数和导出。
4. `Attributes` 的目录位是 16，尾部斜杠或反斜杠也表明是目录。内部元数据为了通用查询可用默认值填充，完整导出应读取原始可选字段。若只看压缩的节点属性，空白大小与真实零字节可能混淆。
5. 数字日期按 Windows FILETIME 保留。文本日期先尝试带时间基准的时间戳，再按系统时区解释本地日期时间。换算以 100 纳秒为一单位，Unix 纪元的偏移是 `116444736000000000`。两个相差一个单位的时间在按秒检索时可以相同，但保留的原始数值仍能区别。不要用压缩后的秒数重写清单。

`Catalog` 的槽位到记录偏移表用紧凑索引表示，仅真实条目分配记录页，每页 512 条。检验导入时加入第 513 条、重复路径、原本只有虚拟祖先而后补入真实目录行的情况。`write_results` 对 EFU 和 CSV 写五个标准列及 CRLF，文本、NUL、M3U 取原文件名，JSON 和 JSONL 按行记录输出。往返验收应比较标准字段语义、原路径与空值，不能要求输入文件的额外列、引号风格或日期字符串逐字节复原。

## 快照的读取和提交

### 磁盘版本与应用版本分开维护

[持久化结构](../../engine/search-cache/src/persistent.rs) 使用 `postcard` 按字段顺序编码，再用 zstd 压缩。`LSF_VERSION` 当前为 10，不能由应用的发行版本号推算。读取入口 `read_cache_with_format` 依次尝试当前布局、`StorageV9`、`StorageV8` 和 `LegacyStorage`。类型参数 `Num<N>` 让错误版本尽早失败。

| 版本 | 能从旧库延续的信息 | 转成当前布局时的处理 |
| --- | --- | --- |
| v7 | 根、忽略和包含路径、事件位置、树、名称索引、重扫次数 | 补空的模式列表，卷历史和本地覆盖均为 `None` |
| v8 | 另有相对排除模式 | 卷历史和本地覆盖均为 `None` |
| v9 | 已有可选卷历史标识 | 本地覆盖为 `None` |
| v10 | 加入可选 `local_folders` | 早期同版可能只记标准目录，仍要比较当前允许的挂载点 |

`None` 表示缺少这份历史信息，`Some([])` 表示本次写入者记录了空的覆盖集合。即使当前没有可补建项，前者也可能触发重写。读取旧文件只返回 `legacy` 信号，由可写实例在下一次保存时升级。用只读查询工具验证旧库，前后摘要应当相同。

### 从字节到可见节点

1. `decode_storage` 用 zstd 解压，`names::decoding` 为反序列化提供临时名称存储。`NameAndParent` 在磁盘上是字符串与可选父索引，内存地址永远不能跨进程保存。解码节点后由 `decode_name_index` 恢复名称所有权。解析完最后一个字段还要读到压缩帧结尾，截断和尾部校验错误可能在此时才暴露。
2. 根若落入当前隐私边界，拒绝公开内容。再用 `resolve_scope` 检查旧根重定向，被判定为权限拒绝时返回错误。普通离线根允许用已存数据打开，实时观察能否恢复还得另行判断。随后重新编译排除模式。
3. `PersistentStorage::check_structure` 从根用栈遍历，确认根存在且无父、节点元数据有效、每个孩子存在且反指正确、节点只遇到一次、所有活动槽都可达。再遍历名称表，比较原始名称地址和长度，每核对一条便消耗刚才的访问位。这样能识别重复引用、错误的键和漏掉的节点，无需为一条尚未验证的裸指针构造字符串。
4. [restore_snapshot](../../engine/search-cache/src/cache.rs) 重建名称索引和 `FileNodes`，将旧子列表排好序，构造新实例，运行 `prune_private_entries` 和 `remove_other_volumes`。两项都必须执行。代码里的布尔按位或 `|` 保证第一项有变化时第二项仍执行，改成短路或会漏掉清理。
5. 重新计算当前允许的本地根集合，只承认与快照已完成集合重合的覆盖。剪枝或覆盖变化会返回需要保存的信号。被撤销的目录必须在第一次查询前剔除，不能等后台观察慢慢清理。

### 保存时的故障边界

`SearchCache::flush_snapshot_to_file_at` 用 `PersistentStorageRef` 借用现有树和名称表，避免为了保存再复制整个索引。借用结构与拥有数据的 `PersistentStorage` 必须产生相同的字段顺序和编码。保存路径由 `cn_watch` 注册，路径与加载来源不同时会触发保存。对已有文件，内容未变且无需落盘游标时直接返回。

```text
需要重扫                         → 拒绝当前检查点
内容已改 / 需要保存游标 / 目标缺失 → 尝试取得保存锁
取可持久化的事件 ID              → 生成借用视图
创建同目录 .sctmp                → postcard 编码 → 刷出缓冲 → 完成 zstd 帧
文件 sync_all 成功               → rename 到正式路径 → 尽力同步父目录
写入成功                         → 更新 dirty 与 events_dirty
```

[write_cache_to_file 与 encode_storage](../../engine/search-cache/src/persistent.rs) 使用压缩级别 1、最多两个压缩工作线程并开启帧校验。创建、编码、缓冲刷新、结束压缩、文件同步或重命名失败时清理临时文件，并向上传递错误。**替换的分界线是成功的 rename**。其前的失败要保持旧目标，之后的目录同步只做尽力保证。重命名后的文件属性读取也可能报错，所以排查时需确认失败阶段，不能仅凭一条错误消息就断言旧文件仍在。

准备给快照加字段时，先决定该值能否从树派生。排序缓存、实例号和进程内代次适合重建。若确实需要改变磁盘布局，冻结当前读取结构，增加新格式版本、旧格式转换和缺值语义，同步更新拥有和借用两份结构。在测试中打开旧库两次，分别验证只读不改字节和首次可写保存后重开。另加截断、损坏引用、写满时最后一次刷新失败以及旧库里带有现已撤销目录的用例。回退旧程序需要它能读取的旧快照副本，向前读取旧格式并不保证老程序能读新格式。

## 权限变化与增量补建

### 从用户点击到第一条新增结果

[LiveModel.requestFolderAccess](../../Sources/EverythingMacNative/LiveModel.swift) 和经典窗口的授权动作调用 `PersonalFolderAccess.request`。后台只检查用户选中的那一个标准目录，通过后把签名记录原子写入配置。切换前，`Engine.open` 按调用方要求先保存有效的当前库，再执行 `PersonalFolderAccess.activate`。激活会重新验证路径并把该目录加入进程策略。若保存或激活失败，返回相应错误。已保存授权与索引已更新是两件独立的事。

[cn_engine_open_scoped](../../bridge/src/lib.rs) 在恢复树后算出 `missing_local_scope()`。标准目录只在与扫描根有祖先或后代关系时进入候选。允许的可浏览挂载点则必须位于根之下。当前优先序依次为下载、桌面、文稿、影片、音乐、图片、其余挂载点。补建次序与授权掩码的位序独立。以下伪代码保留了影响行为的分支。

```text
pending = 现在允许的本地范围 - 快照已完成且仍允许的范围
privacy_expanded = pending 非空
若是活动打开，并且 pending 非空，并且扫描根不在任何待补目录之内或其本身
    只有一个待补项且未启用自动本地卷
        同步调用 add_local_folder
        成功后清除 privacy_expanded
    其他情况
        将 pending 放进 scope_paths
        清除 privacy_expanded，报告 scope_updating
只读打开不主动补建
活动调用方收到仍为真的 privacy_expanded 时走完整扫描
```

例如，原快照覆盖普通项目且不包含桌面。本次只确认桌面、自动卷未启用、扫描根为主目录，走同步补建。此时可在首个查询中搜到 `Desktop/Coding/samplekit`。若扫描根就是 `Desktop/Coding`，授权范围包含扫描根，应保留整根重扫语义。若同时新增下载、桌面和一个卷，则先返回原来可以查询的部分，并通过轮询逐项发布。

### 中断后为什么能接着做

[advance_local_scope](../../bridge/src/live.rs) 每次轮询最多发布一个新增根。先在锁外读取，由 [EventScan::scan](../../engine/search-cache/src/cache.rs) 在 `verify_scope` 打开时重新检查标准目录状态或挂载资格及实际路径。目录排队期间可能被移走、改成链接或转给云同步，读到它时仍须满足条件。补建沿用已有根的包含、忽略、排除模式，`max_event_id` 为 `None`，不冒用一次文件系统事件。

分步应用结束后，只有未标为缺失的根才执行 `finish_local_scope`。此函数按序插入已完成集合。队列前进会报告 `scope_published`，它提示调用方刷新，不能单独证明该目录已可读。补建过程中保存，允许先落盘已经合并的节点，但未完成根仍不能记为覆盖。下次启动重新求差集，已有部分在合并时复用，缺失部分继续补齐。

建议拿一个三阶段夹具验证这个契约。第一阶段建立只含普通目录的索引，保存后从磁盘移除一个哨兵文件。第二阶段启用单项补建，在普通观察尚未介入时，桌面命中而库中的哨兵仍在，说明没有悄悄全扫。第三阶段让常规观察恢复，哨兵最终应被移除。针对多项补建，改成只完成第一个根就保存，另开进程分别模拟撤销、重定向和正常恢复。可复用 [personal_scope_open.py](../../Tests/personal_scope_open.py) 的阶段设计。

## 后台观察和离线对账

### 先看生产入口

[watch(state)](../../bridge/src/live.rs) 先重新解析活动根，再核对事件历史和 ID。两个历史标识都有值却不一致，或旧库事件 ID 大于这台 Mac 的当前值，都要求重建。旧库缺少历史标识且现在能取得时会补记，并将库标为待保存。随后实际调用 [private_watch::start](../../bridge/src/private_watch.rs)，通过 [EventWatcher::scoped](../../engine/everything-mac-sdk/src/event_stream.rs) 把自定义观察工作交给后台线程。

项目沿用 `FsEvent`、事件标志、历史 ID 和丢失批次处理接口。**正常启动后补齐离线变化依赖重读允许目录并与树比较**。从 `watch` 顺着实际调用可以看到，当前观察器启动时没有收到一份从保存 ID 开始的全盘历史日志。把历史检查通过理解成已经扫完离线变化，容易过早给出“文件不存在”的结论。递归监听整盘还可能在回调送到应用前触碰被排除的位置，事后过滤事件解决不了这件事。

### 为什么文件名未变也要更新大小

覆盖文件时，父目录时间可能保持不变。仅靠目录时间和新增、改名通知，会让用户看着刚保存的文件等上几十秒。[工作区](../../Sources/EverythingMacNative/LiveModel.swift)和[经典窗口](../../Sources/EverythingMacNative/ClassicApplication.swift)共用 [Engine.poll](../../Sources/EverythingMacNative/NativeIndex.swift)，轮询时至多每 750 毫秒向观察线程提交一次最新可见范围。只保留最后一次提示，窗口隐藏或切到索引动态后撤销。没有为每行添加定时器或文件监听器。

[Observer::check_visible](../../bridge/src/private_watch.rs) 每次在锁内取最多 32 条当前记录。超过一批的高窗口逐批轮转，滚动到其他位置或查询变更后从新的首行开始。在锁外核对允许范围内的本地普通文件。沿途禁止跟随符号链接，不读取正文。旧代次、已更换的观察器、节点被重用、路径或属性已更新时，放弃晚到的数据。仅提交变化的属性，不推进文件系统历史游标。名称列表沿用原选区，需要大小过滤或日期排序时才按查询依赖重新计算。离线清单不走这条路径。普通轮转仍负责不可见行，750 毫秒是发送间隔，不是承诺的刷新时间。

复验时用稀疏文件改变逻辑长度，保留父目录修改时间。检查大小、排序和选区，再切到另一页或隐藏窗口，确认不再主动读取旧范围。另看[可见范围测试](../../bridge/src/private_watch/visible_tests.rs)中的挂载点、排除规则、停用监听和路径调包。

### 目录如何进入观察队列

`Observer::new` 把根、根内允许的主目录、已开放标准目录和显式包含项放进优先检查列表。根为 `/` 时另有 `/Users/Shared` 与 `/Volumes`。目录去重后进入 `queue` 和 `scheduled`。后续枚举发现未安排的子目录，会将高频目录下非隐藏的直接子目录放到前面，其他项放到队尾。

[DirectorySignals](../../bridge/src/private_watch.rs) 用 kqueue 的 `EVFILT_VNODE` 注册部分目录。事件专用文件描述符带 `O_EVTONLY`、`O_DIRECTORY` 和 `O_NOFOLLOW_ANY`，注册时再对比设备号和 inode。描述符预算最多为当前软限制的四分之一，且不超过 1024。删除、改名或撤销信号会让对应描述符退役。未注册的目录仍有轮转检查机会，不能假定每个文件都有专门的监听器。

| 常量或限制 | 当前值 | 含义 |
| --- | --- | --- |
| `TICK` | 180 毫秒 | 一轮结束后等待下一轮或停止信号 |
| `HOT_INTERVAL` | 850 毫秒 | 再检查优先目录的间隔，仍受目录时间戳判断影响 |
| `SLICE` | 16 毫秒 | 普通队列在检查完一个目录后查看时间预算 |
| 普通队列 | 一轮至多取 96 项，事件积累到 512 时可提前结束 | 一次大目录检查可能超过预算，这些数字并非硬延迟上限 |
| `ATTRIBUTE_INTERVAL` | 35 秒 | 目录时间戳未变时，超过该间隔再次轮到它才重新枚举 |
| `MOUNT_INTERVAL` | 2 秒 | 重新读取挂载表，`/Volumes` 信号也可以提前触发 |

`Observer::check` 先看隐私、路径排除、挂载、glob 和自身保存目录。用不跟随路径中任何链接的目录描述符打开后，取 inode、目录修改秒及纳秒作为比较依据。信号会使相应缓存失效。需要枚举时，短暂取得锁复制 `indexed_children`，随后基于已打开的目录句柄读取子项。磁盘读不能长期占着引擎锁。

- 新名字产生创建事件。已知类型改变可产生重命名标志。旧索引存在、完整枚举后消失的名字会产生删除事件。一对真实改名可表现成旧名移除和新名新增。
- 已有有效元数据的非目录项，用逻辑大小和修改时间的整秒值检查变化。相同大小且同一秒内改写的内容未必触发这条检测，不能把这套观察当作内容审计记录。
- 打开或枚举错误与成功读到空目录要区别处理。读取条目中途出错时本次局部 `changes` 不发布，以免把尚未读到的剩余项当作全部删除。
- `deliver` 给一批比较产生的事件填写同一个 `current_event_id()`。时间线里多个条目可能共享一个 ID，事件列表也只保留最近 500 条。两者都不适合作为唯一行标识或完整操作历史。

复现离线对账时，先让活动观察器确认 `first.md`，正常终止并等进程退出。离线删除它并保留另一个文件，再对相同配置执行不带根的 `wx watch`。第一次 `wx live` 可能仍看到旧行，等到旧名消失且保留项仍在才通过。为测试设有限截止时间并记录结果，禁止用一次固定睡眠代替条件断言。

## 变更应用和保存边界

读 [cn_poll 与 apply_events](../../bridge/src/live.rs) 时，把收到事件、读完文件系统、树已改完、磁盘已保存分开记录。每批工作按下面的路径流动。

```text
cn_poll
  有待补建根 → advance_local_scope
  否则 → 继续前一批 → 重试已经返回的停滞任务 → 接收新批次
    plan_fs_events → EventScan → 锁外 scan → ScannedEvents
    into_changes → PendingChanges → 分步 apply_changes
  结构变动 → 清空结果和旧 generation，标记 dirty
  仅属性变动 → metadata_changed，按需刷新有依赖的视图
  全部步骤结束后才推进该批事件 ID
```

### 合并变化时保留哪些信息

[plan_fs_events](../../engine/search-cache/src/cache.rs) 在隐私过滤前记录批次最大 ID，保留历史结束、丢失和回绕等全局信号。空操作也可能推进位置。纯属性事件尽量按节点身份原地更新，涉及创建、删除、改名或目录所有者变化则须重新核对结构。根的属性事件如果无法原地更新，转入重扫。避免把一次根属性变动当成普通子目录在轮询路径里遍历全盘。

`split_scan_paths` 按深度再按路径排序去重，保留最上层受影响的路径，同时剔除已经被结构扫描覆盖的属性读取。例子中有 `/p/A`、`/p/A/a`、`/p/AB` 三个结构事件和 `/p/B/z` 的属性事件，结果应保留 `A`、`AB` 两棵子树和 `B/z` 的属性工作。按字节前缀合并会漏掉 `AB`。

扫描时 `ScanConfig::scan` 对不存在或无法取得属性的路径产生 `Missing`，被排除的现存路径产生 `Ignored`，其余用 `walk_it_without_root_chain` 取得 `Walked` 子树。`on_disk_name` 核对真实拼写。比如 `Foo` 改成 `foo`，不区分大小写的卷上旧路径仍可能解析成功。[apply_folder](../../engine/search-cache/src/changes.rs) 记录报告名与实际名，检查旧别名当前是否仍以原拼写存在后再移除。对 Unicode 组合字符和区分大小写的卷，直接把所有比较相等的名字合为一个会误删合法兄弟项。

[PendingChanges](../../engine/search-cache/src/changes.rs) 运行时用栈保存尚未应用的步骤。`Folder` 仅持有该层发生变化的名字，缺席的兄弟项应保留。`Merge` 拿到完整子列表，才可移除没有出现在本轮枚举中的孩子。`Fill` 分批填充新目录，`Remove` 从深处开始删除，`Attributes` 按身份和类型复核原地写入。新目录填充、移除及属性分片使用 `STEP_ITEMS = 4096`，不能把它理解为所有目录合并的硬限制。相同路径上由文件变为空目录，即便子项数没动也要让文件与文件夹过滤器重新计算。

### 多轮应用、停滞与重试

每次常规 `apply_events` 的目标预算是 10 毫秒，最多取 16 批。任务已在读取时，不在下一轮长时间等它。应用步骤至少做一步，到达期限可暂停。中间状态必须保持父链完整、孩子有序、名称列表正确，这样两轮之间仍能查树。直到步骤耗尽，`apply_changes` 才消费 `max_event_id`。当应用自己在扫描期间移走文件，`removed_during_walk` 在批次完成后再核对这些移除，避免旧读取把文件重新带回。

`PendingWalk::stalled` 观察的是没有读进展的时间，默认阈值 10 秒。普通批次停滞时，`set_aside` 保留最早未完成批次之前的游标，取消旧读取并允许后来变化前进。旧任务返回时丢弃其过时输出，`walk_again` 按当前磁盘状态重新读原来的路径和属性请求。权限补建没有可回放的事件位置，停滞时转入要求重建的状态，不能提前登记覆盖。

假定已处理到 100，101 的目录读取卡住，后面的批次推进到 118。此时 `stalled_from = 100`。若确实发生保存，`cn_checkpoint` 写入 `min(118, 100) = 100`，保留 `events_dirty`。所有停滞项重试并应用完毕后才解除限制。定期保存传 `include_events = false`，单纯的事件进度不强制重写整个文件。退出或切换时传 `true`，可以将仅游标的变化落盘。检查点允许比当前内存落后，绝不能跨过未解决的批次。

事件兼容层还处理 `UserDropped` 等标志。符合 `is_replayable_drop` 的批次触发 `replay_dropped` 重启观察，原地没有进展又丢失、连续重试达到 8 次仍未完成，或发生不可恢复的内核丢失、事件编号回绕等情况时转入重扫。人工注入这些标志的单元测试验证状态转换，真实离线补录仍要用目录对账测试。

## 失败处置与故障追踪

### 哪些失败应保留什么

| 阶段 | 保留或恢复 | 修改时必须防住的回归 |
| --- | --- | --- |
| 整库扫描取消 | 旧引擎继续服务，尚未有库时提供重新扫描 | 阻塞的系统调用稍后返回，不得把用户已取消的结果安装回去 |
| 切换外部库失败 | 有旧实例时按 `keepCurrent` 保留，恢复原快照来源、实时状态和查询 | 保存出错后仍关闭原句柄，或把外部库当作本地目标覆盖 |
| 首次载入损坏的本机库 | 完整工作区走重建，经典窗口按其打开和重试流程提示 | 把损坏或空数据当作一次成功的完整扫描 |
| 更新时引擎状态失效 | `contain` 或中毒锁处理要求重扫，禁止保存失效树 | 强行清掉 `needs_rescan`，把可能不一致的节点写回旧库 |
| 观察通道断开 | 上报 `watcher_stopped`。完整工作区暂停实时更新，CLI 观察进程会尝试重新注册 | 界面继续显示更新正常，或前面已应用结构变化却没清掉旧行 |
| 保存失败 | 保留错误和未保存状态供调用方处理，按失败阶段核对磁盘目标 | 把失败当成功更新“已保存”时间，或依赖退出时一定还会有下一次重试 |

[Engine.scan](../../Sources/EverythingMacNative/Engine.swift) 的临时句柄在扫描队列生成，回到串行队列还要用 `cn_scan_current` 校验请求，再转移选区、安装新句柄、释放未采用的资源。[cancellable_scan](../../bridge/src/live.rs) 约每 25 毫秒检查取消。若底层系统调用仍在阻塞，调用者可以提前返回，进程级 `SCAN_ACTIVE` 仍会阻止新的完整扫描占用更多线程。看到“上次扫描仍在等待”时，先找未响应的卷或未结束的系统访问。不要在回调里无间隔重试。

[LiveModel.scan](../../Sources/EverythingMacNative/LiveModel.swift) 失败或取消时恢复旧计数与状态，并暂停自动重扫。成功才更新 `indexEpoch` 和已载入范围。保存的偏好与实际载入范围可能暂时不同，例如用户刚取消按新设置重建。排查时同时记录 `prefs.root`、已载入的 `root`、`loadedIgnores`、`loadedIncludes` 和 `loadedPatterns`。偏好解析失败时，已有可用库的完整工作区会保留库中的范围，避免直接按默认根重扫。

### 按用户现象缩小范围

| 现象 | 第一个有区分度的动作 | 后续检查 |
| --- | --- | --- |
| `desktop/coding/samplekit` 查不到 | 在相同活动实例先查唯一叶名，再查完整片段 | 两者都没有就查 `folders.Desktop`、根、排除、`scope_updating`。叶名存在时核对返回的完整路径，再调查路径匹配 |
| 内容能查到，重新打开又消失 | 完成一次正常退出，保留测试库副本，再比较相同策略下的活动和离线数据 | 查看保存错误、签名是否改变、已完成覆盖、加载来源和启动时的剪枝 |
| 页面上同时出现旧名和新名 | 使用临时根分别执行仅大小写改名与普通跨目录移动 | 核对 `on_disk_name`、`respelled_from`、父目录的完整合并和最终同名列表 |
| 刚授权就能搜到，但稍后总数又变化 | 观察 `scope_published`、`scope_updating`、`walking`、`metadata_indexing` | 区分多根补建、普通对账和属性更新。总数不变也可能刚好一增一删 |
| 每次保存都产生新的索引变化 | 将测试配置移到扫描根外，比较一次保存后的事件 | 检查 `own_folders` 对原路径和解析后路径的处理，尤其是配置目录通过链接访问时 |
| 切换配置后仍看到旧文件 | 查当前进程的配置目录与套接字，再查 `loaded_from` 和检查点路径 | 不要拿另一个进程的 `wx search` 作为当前窗口已经刷新或保存的证明 |

## 隔离验收

按改动选择一组验证即可。以下是供维护者执行的命令，没有预设已经在某个系统版本通过。先按[构建步骤](../AGENT_GUIDE.md)生成 `build/Everything.app`。命令从仓库根运行。只使用合成目录，不需要修改系统隐私设置。

### 一个小夹具同时验证树、只读查询、失败保护和清单

这段脚本使用 Python 标准库。临时主目录、资料目录和扫描根彼此分离。每条子命令有 15 秒限制。临时目录由上下文管理器回收，只输出合成结果。

```sh
python3 - <<'PY'
from pathlib import Path
from tempfile import TemporaryDirectory
import json, os, subprocess

wx = Path("build/Everything.app/Contents/MacOS/wx").resolve(strict=True)
with TemporaryDirectory(dir="/private/tmp", prefix="wx-tree-") as temp:
    work = Path(temp)
    home, profile, root = (work / n for n in ("account", "profile", "root"))
    for directory in (home, profile, root):
        directory.mkdir()
    (profile / "preferences.json").write_text('{"localSearchEnabled":false}')
    env = dict(os.environ, HOME=str(home), EVERYTHING_PROFILE=str(profile))
    db = profile / "everything-mac.db"
    def run(*args, index=db, ok=True):
        p = subprocess.run([wx, "--index", index, *args], env=env, text=True,
                           capture_output=True, timeout=15)
        assert (p.returncode == 0) == ok, (args, p.returncode, p.stderr)
        return p.stdout

    for name in ("a", "b", "skip", "Album.photoslibrary"):
        folder = root / name
        folder.mkdir()
        (folder / "note.txt").write_text(name)
    assert json.loads(run("scan", root, "--exclude", "skip/**"))["count"] == 5
    saved = db.read_bytes()
    rows = json.loads(run("search", "exact:note.txt", "--format", "json"))
    assert {r["filename"] for r in rows} == {str(root / n / "note.txt") for n in ("a", "b")}
    assert int(run("search", "", "--count")) == 5
    assert db.read_bytes() == saved
    run("scan", root / "missing", ok=False)
    run("scan", root, "--exclude", "../forbidden", ok=False)
    assert db.read_bytes() == saved
    assert not db.with_suffix(".sctmp").exists()

    efu = work / "test.efu"
    path = r"D:\Lab\note,1.txt"
    efu.write_text('Filename,Size,Attributes\n' +
                   f'"{path}",7,32\n"{path}",9,32\n', encoding="utf-8")
    rows = json.loads(run("search", "", "--format", "json", index=efu))
    assert [(r["filename"], r["size"]) for r in rows] == [(path, 9)]
    print("自定义根、同名、隐私与模式、失败保留、EFU 去重与拼写均通过")
PY
```

### 有针对性地选测试

```sh
source scripts/env.sh
app="$PWD/build/Everything.app"
wx="$app/Contents/MacOS/wx"
```

| 改动 | 从下列命令中选择 | 断言重点 |
| --- | --- | --- |
| 路径边界或重定向 | `cargo test --locked --release -p fswalk --lib privacy::tests` | 同名项目保留、私有祖先拦截、链接目标先分类 |
| 过滤和包含例外 | `cargo test --locked --release -p fswalk --test exclusions` | 完整父链判断与逐项剪枝等价 |
| 库格式与写入错误 | `cargo test --locked --release -p search-cache --lib persistent::tests` | v7、v8 旧库只读不改写、最终刷新错误、失败保留及借用编码 |
| 树或名称表解码 | `cargo test --locked --release -p search-cache --lib damaged_structure_is_rejected` | 破坏根、父子关系或名称映射后拒绝载入 |
| 分步应用 | `cargo test --locked --release -p search-cache --lib tests::live_steps` | 每次暂停树仍完整，最终路径集合与独立目录枚举一致 |
| 槽位复用 | `cargo test --locked --release -p everything-native --lib selection_remap_tracks_ids_but_rejects_reused_nodes` | 旧选区不会跟着槽号跳到其他路径 |
| 读取停滞 | `cargo test --locked --release -p everything-native --lib checkpoint_stays_behind_stalled_walks_until_retries_finish` | 保存游标不越过未完成的重试 |
| 权限与恢复 | `python3 Tests/personal_scope_open.py "$app"` | 单项激活、多项优先顺序、中途保存、撤销、重定向 |
| 禁止访问的位置 | `python3 Tests/privacy_scope.py "$wx"` | 合成目录的受保护读取陷阱确实生效，边界变化不污染快照 |
| 观察和离线对账 | `python3 Tests/watch.py "$wx"` | 写者互斥、运行中创建和改名、停机删除、重启补录 |
| GUI 与活动实例 | `python3 Tests/live_profile.py "$app"` | 已登录的图形会话下，隔离实例、套接字、保存与退出 |
| EFU 与导出 | `cargo test --locked --release -p search-cache --lib file_list::tests` | 虚拟祖先、跨页、重名和最后一行更新 |

查看测试本身往往比增加轮数更有价值。[损坏库夹具](../../engine/search-cache/src/tests/damaged_index.rs) 和 [分步应用夹具](../../engine/search-cache/src/tests/live_steps.rs) 提供了断言结构的写法。[桥接测试](../../bridge/src/lib.rs) 可以注入事件、暂停目录读取并检查检查点。[隐私测试](../../Tests/privacy_scope.py) 会先验证读取陷阱有效，再验证预期路径不触发陷阱。[观察测试](../../Tests/watch.py) 展示了如何启动、等待条件和正常终止写者。若还改了共享接口，参考 [interchange.py](../../Tests/interchange.py) 的离线清单与回环服务对照。

运行 Cargo 时检查实际匹配的测试数，过滤器过期时即使零项也可能正常退出。对旧格式增加读写兼容用例时，记录输入来源、旧版和新版布局、首次读取前后文件摘要、第一次可写保存后的再次读取结果。对于增量优化，记录同一合成根下完整扫描与增量收敛后的路径集合差异、类型和缺值，再分别记录首个可查询时刻、最后一个根发布时刻、首次完整保存耗时。交接只附命令、预期、实际、未覆盖的平台与剩余风险，避免上传真实用户目录结构、索引和权限记录。
