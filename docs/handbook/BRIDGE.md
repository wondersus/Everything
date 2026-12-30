# Swift、Rust 与命令行怎样共用一套搜索

[手册目录](README.md) · [索引和恢复](INDEX.md) · [匹配与排序](SEARCH.md) · [原生应用](MAC_APP.md) · [行为验证](../VALIDATION.md)

这篇解决三类问题。给表格添一列时，数据要穿过哪些内存边界？同一句查询为何可能在窗口、命令行与离线清单产生不同顺序？给别人一个接入点时，哪些状态属于调用方，哪些由引擎维护？所有路径以仓库根为基准，契约按 1.1.5 解释。实现发生变化后，同时更新声明、调用者和测试。

## 1. 先决定接哪条线路

| 任务 | 首先尝试 | 数据来源 | 最容易遗漏的差异 |
| --- | --- | --- | --- |
| 给桌面结果表补一个字段 | [Swift Engine](../../Sources/EverythingMacNative/NativeIndex.swift) → [C 声明](../../Sources/CNative/include/everything_mac_native.h) → [Rust 桥](../../bridge/src/lib.rs) | 当前窗口的结果向量 | 高亮、排序、页面、选区有各自的状态，页面带代次 |
| 写一次性报表 | [wx search](../../bridge/src/cli.rs) | 指定的本地快照或 EFU | 一次命令自行打开数据源，测试要明确排序和输出格式 |
| 给同一台 Mac 的工具接实时文件名搜索 | [wx live](../../bridge/src/cli.rs) → [Unix 套接字](../../bridge/src/ipc.rs) | 相同配置下的活动引擎 | 每次请求重新求值，窗口里的个人偏好不自动成为协议字段 |
| 做可重复的排序实验 | [差分运行器](../../Tests/benchmark_replay.py) | 两个独立进程各自打开同一个合成样本 | 避免共用全局取消状态，连续键入序列要完全一致 |
| 维护已有只读服务 | [服务入口](../../bridge/src/service/mod.rs) 与 [共享设置](../../Sources/EverythingMacNative/SharingView.swift) | 服务自行加载的索引，按文件修改时间刷新 | 当前搜索框里的内容不等于服务的可见范围；下载另设目录 |

便携选择是先用 `wx` 子进程。只有要直接控制请求所有权、有状态的排序、分块结果或交互式取消时，才值得进入 C ABI。仓库当前提供随应用构建的接口，未承诺不同版本的动态库可以任意互换。对照程序须先确认两份头文件中涉及的签名一致。

## 2. 从成品向下找实现

[构建脚本](../../scripts/build.sh) 先生成 `libeverything_native.dylib`，再链接 Swift 可执行文件，单独编译 [wx_main.c](../../Sources/CNative/wx_main.c)。应用包的 `Contents/MacOS/Everything` 与 `Contents/MacOS/wx` 都通过运行路径找到 `Contents/Frameworks` 中的动态库。`wx` 的 C 主函数忽略管道关闭信号并进入 `cn_cli_main`，参数解析在 [cli.rs](../../bridge/src/cli.rs)。[bridge/build.rs](../../bridge/build.rs) 把应用版本带给 Rust。只改 Cargo 包的内部版本不会自动得到所需的发行版号。

在项目根目录检查当前构建，以下命令只读。

```sh
app="$PWD/build/Everything.app"
wx="$app/Contents/MacOS/wx"
"$wx" --version
otool -L "$wx"
otool -L "$app/Contents/MacOS/Everything"
xcrun vtool -show-build "$app/Contents/MacOS/Everything"
xcrun vtool -show-build "$app/Contents/Frameworks/libeverything_native.dylib"
```

若 `wx` 可运行但界面读到旧结果，先确认启动路径、索引路径、配置和版本。若改变 Rust 后 Swift 的行为完全不变，确认测试使用了本次封包的库。SwiftPM 对额外链接路径中的库变动没有完整的依赖跟踪，构建脚本比较时间并处理旧链接产物。不要用另一个应用包里剩下的库进行发布验收。

## 3. 跨过 C 边界前把所有权写在纸上

[头文件](../../Sources/CNative/include/everything_mac_native.h) 中有三类资源。`CNEngine` 和 `CNRequest` 是不透明句柄，`CNBuffer` 是指针与字节长度的值结构。Swift 不需要知道 Rust 状态在堆上怎样排布。

| 资源 | 谁创建 | 有效时间和释放 | 常见错误 |
| --- | --- | --- | --- |
| 引擎 | `cn_engine_open[_scoped]` 或 `cn_scan` 的输出参数 | 发布给串行队列后只由该队列替换或关闭，结束调用 `cn_engine_close` | 在仍有分页任务时销毁，或者替换成功后又由临时所有者释放 |
| 搜索请求 | `cn_request_new` | `cn_search_ex` 完成之前始终有效，结束调用 `cn_request_free` | 把取消视作已经结束并提前释放 |
| 扫描请求 | `cn_scan_request_new` | 扫描和读取进度时都要存活，最后同样释放请求 | 只看扫描完成就发布，忽略期间新开的索引或取消 |
| 返回缓冲区 | Rust `buffer_bytes` 将字节装入独占切片 | 原样传回 `cn_buffer_free` 恰好一次，成功、出错、过期均一样 | 当作以零结尾的字符串读取，或把裸指针交给稍后执行的解码任务 |
| 字符串入参 | 调用者提供 UTF-8 C 字符串 | 在调用期间保持有效。Swift 在嵌套的 `withCString` 闭包内调用 | 保存内部指针留给另一个线程，或让输入中的零字节造成截断 |

查看 [NativeIndex.swift 的 decode](../../Sources/EverythingMacNative/NativeIndex.swift)。`defer` 覆盖正常返回、JSON 解码失败和业务错误。`Data(bytes:count:)` 按长度复制，接着 `JSONDecoder` 解成 `Reply`。`status == "error"` 转为错误，其他状态由各自调用点决定。Rust 的 `guarded_with` 将普通失败或被捕获的异常转换成错误结果，不能依靠它恢复无效指针，也不能断言发生异常后的引擎仍适合继续写入。

最小的调用顺序如下。伪代码省略错误分支中的重复释放，实际程序可以参考 [open_memory.c](../../Tests/open_memory.c) 和 [benchmark_replay.py](../../Tests/benchmark_replay.py)。

```text
engine = null
decode_and_free(cn_engine_open(fixture, &engine))
确认成功且 engine 有效
try
    decode_and_free(cn_sort(engine, sortJSON))
    token = cn_request_new()
    try
        search = decode_and_free(cn_search_ex(engine, token, 1, query, "", false, 0, ""))
    finally
        cn_request_free(token)
    if search.status == ok
        page = decode_and_free(cn_rows(engine, search.generation, 0, 128))
        if page.status == ok and 结果仍属于当前查询
            展示 page.rows
finally
    cn_engine_close(engine)
```

给 Python 写最小绑定时，`CNBuffer` 必须按值返回，`len` 对应 `ctypes.c_size_t`。把 `restype` 留空会沿用 ctypes 默认整数返回约定。用 `string_at(data, length)` 取字节，在 `finally` 内释放。测试库由使用者自己构建，输入选本仓库合成数据。C 调用发生在本进程里，错误的函数声明会使整个测试进程失败。

## 4. 一次查询究竟发布了什么

[Engine.search](../../Sources/EverythingMacNative/NativeIndex.swift) 创建请求，在串行队列内按需同步隐藏路径、排序状态、执行查询，再为命中读取首个 128 行页面，最后回到主队列。`appliedSort` 和 `appliedOmissions` 是对已写入当前引擎配置的缓存。`handle.didSet` 清空二者，并调用 `cn_ipc_bind` 重新绑定本地查询服务。新引擎即使视觉设置相同，也要重新应用一次这些配置。

`cn_search_ex` 有八个参数，最后四项特别容易传错。

| 参数 | 语义 |
| --- | --- |
| engine / request | 引擎句柄与本次查询的请求 |
| generation | 上层发出的结果代次，接受结果时原样核对 |
| query | 实际执行的搜索表达式。窗口文本可能要先经过宏展开 |
| directory | 限制范围。全库为有效空串。它和 `path:` 过滤条件的含义不同 |
| case_sensitive | 大小写敏感开关。进入 Rust 的 `SearchOptions.case_insensitive` 时取反 |
| flags | 位 1 是匹配路径，2 是整个单词，4 是正则，8 是忽略变音，16 是模糊文件名。16 与 8 可组合，16 与 1、2、4 中任一位同时出现会返回错误 |
| category | 分类约束。选侧栏目录类别时可以是 `folder:`。普通搜索使用空串 |

`cn_search_ex` 成功响应里的 `fuzzy_terms` 是保留原始大小写的正向裸词。界面只为可见文件名计算不连续的标记位置。普通 `highlights` 保留其他词项，两类标记与结果按同一代次提交。

[排序状态](../../bridge/src/sort.rs) 通过 `cn_sort` 单独写入。有效键包括 `automatic`、`relevance`、`filename`、`fullPath`、`size`、`logicalSize`、`mtime`、`ctime`。JSON 中 `direction` 取 `asc` 或 `desc`。`size` 对应分配空间，`logicalSize` 对应逻辑大小。列排序、默认目录提升、按相关性评分是不同路径。`null` 清除显式状态。想比较 GUI 与 CLI，要写清楚每一边的具体含义，不能只比显示标题。

一次成功的搜索返回 `generation`、`total`、`search_ms`、`search_and_sort_ms`、`highlights`。命中 ID 留在 `State.results` 中。`search_ms` 在不同分支的计时点有差异，`search_and_sort_ms` 仍然不含首屏绘制。列表第一次拿到数据需要额外的 `cn_rows`。

### 4.1 从第 128 行翻到第 129 行

[page.rs](../../bridge/src/page.rs) 负责一次限长读取。调用方可以继续使用 `cn_rows` 的 JSON，两个窗口通过 [RowDelivery.swift](../../Sources/EverythingMacNative/RowDelivery.swift) 的 `cn_visit_rows` 同步接收相同的行。Rust 先取得一页数据并释放索引锁，再调用 Swift。指针和 UTF-8 路径仅在单次回调内有效，Swift 复制为自有值后才跨队列发布，状态缓冲仍须交给 `cn_buffer_free`。日期 0 表示缺值，大小用存在位区分未知和零。EFU 超过 Int64 的单个大小在窗口标为未知，原始 JSON 继续保留该无符号数。过期代次不调用访问者。

用 [native_properties.sh](../../Tests/native_properties.sh) 对照两条路径。修改结构体时同时更新 Rust 的 `repr(C)`、C 头文件与 Swift 转换，核实本机和 Windows 路径、目录、空值、末页、越界和旧代次。

设命中 135 条，调用 `cn_rows(handle, g, 0, 128)` 得位置 0 至 127，下一次从 128 开始只剩 7 条。请求从 135 开始时返回空数组。如果一次要 10,000 条，C 桥会裁到 256 行。分页循环应按实际条数推进，收到过期响应要退出当前循环，不能在旧位置无限等待。`start.saturating_add` 与总数上限一起防止超大偏移造成越界。

每行的 `index` 是结果位置，`id` 是节点槽位，`path` 是展开的路径。这三者都不能单独证明某个稍后执行的文件操作仍指向之前那个文件。操作前重新解析保存的选区身份，具体步骤见[工作流](WORKFLOWS.md)。

`cn_rows` 展开缓存里的节点。它不会为每条记录同步发起文件系统元数据读取。EFU 有来源记录时，即使 `size` 未提供，`metadata_loaded` 也可以为真。丢失的值、真正为零的值和目录要分别呈现。表格的时间字段和 `wx` 互换记录的 FILETIME 不属于同一线缆格式。照抄数值通常会得到完全错误的日期。

EFU 清单里的 Windows 盘符、反斜杠和相对路径必须原样显示和复制。核对 `cn_rows`、`cn_select`、`cn_selected` 与 `cn_selection_paths` 的返回值时，四者都应采用来源记录的 `filename`。引擎仍用虚拟树定位节点。若离线选区的代次过期，`cn_select` 返回 `stale`，界面要重新取得当前页。不要把清单显示文本当成本机路径来读取图标、预览或发起拖放。

两个窗口把当前页的真实可见范围交给 `Engine.poll`。调用 [cn_watch_visible](../../bridge/src/live.rs) 只登记行范围，不阻塞等待磁盘。代次取自成功显示的结果，不能用仍在排队的查询号。零长度表示撤回提示。即使提示被丢弃，原有目录观察仍会继续。

### 4.2 取消、过期与错误怎样区分

| 事件 | 可能收到的值 | 正确操作 |
| --- | --- | --- |
| 用户追加字符，旧匹配主动退出 | `cancelled` | 释放响应，不把旧查询作为零命中显示，不写入成功历史 |
| 新查询已发布，旧页面刚出队 | `stale` | 丢弃旧页，按最新代次和可见范围请求 |
| 当前查询本身无匹配 | `ok` 且 `total = 0` | 等上层确认输入已稳定后给空状态 |
| 输入表达式不合法或索引不可用 | `error` 与消息 | 保留输入，明确错误发生在解析、载入还是运行 |
| 导出时结果已变 | 导出函数返回错误 | 让用户按新结果重新导出，保留已有输出文件 |

`cn_cancel` 使旧查询不再值得继续工作。`generation` 阻止已经完成的旧工作污染当前结果。`indexEpoch` 区分索引替换，`selectionEpoch` 区分选区。只加一个全局 `isLoading` 遮罩，无法解决并发回调先后颠倒的问题。

## 5. 扫描、替换和服务重绑定

扫描在 `scanQueue` 构建独立的替代索引。进度计时器取 `cn_scan_count`，并不直接访问旧索引。用户此时可以在有效旧索引上搜索。扫描结束后改变所有权的动作回到引擎串行队列。

1. 检查扫描是否成功，再检查 `cn_scan_current`。一次成功完成的旧扫描也可能已被用户的新意图取代。
2. 在旧句柄仍可用时处理选区转移。失败路径清理临时句柄。
3. 关闭旧句柄，安装新句柄。更新属性触发缓存失效和 IPC 重绑定。将临时所有者的句柄清空，避免二次释放。
4. 主线程按代次验收并更新页面。对尚未完成补建的范围，继续走 `cn_poll` 和现有的后台更新逻辑。

`cn_engine_open_scoped` 与 `cn_engine_open` 的差异涉及真实本地目录的补建。普通快照、用户选取的离线文件和隔离验证不能一概开启自动补建。`Engine.open` 还会依据 `saveCurrent`、`keepCurrent` 选择先保存、保留或关闭。打开失败时先区分 `OpenIndexError.checkpoint`、`.permission`、`.open`，错误目标不同，恢复动作也不同。保存失败时贸然切换会失去最后一份尚未落盘的状态。

## 6. 给其他程序一个可核验的输出

### 6.1 不需要真实索引的第一个命令

```sh
wx="$PWD/build/Everything.app/Contents/MacOS/wx"
sample="$PWD/docs/handbook/example.efu"
lab=$(mktemp -d -t everything-bridge)
mkdir -p "$lab/profile"
printf '%s\n' '{"localSearchEnabled":false}' > "$lab/profile/preferences.json"
EVERYTHING_PROFILE="$lab/profile" "$wx" -i "$sample" search coding --sort relevance --limit 1 -f json
EVERYTHING_PROFILE="$lab/profile" "$wx" -i "$sample" search 'folder: exact:Coding' --count
EVERYTHING_PROFILE="$lab/profile" "$wx" -i "$sample" search 'ext:pdf' --offset 1 --limit 1 -f jsonl
```

第一条得到 JSON 数组，第一项的 `filename` 以 `Desktop\Coding` 结尾，`directory` 为真。第二条输出 1。第三条只输出一行 JSON。要在管道中消费文件路径，若文件名可能含换行，优先用 `-f nul` 或结构化输出。不要用按空格分割的字符串再拼成文件动作。

### 6.2 一份快照与一个活动实例

- `wx search --fuzzy` 默认使用相关性，可显式覆盖排序。实时查询用 `wx live --fuzzy`，它将 16 写入套接字请求中的 `flags`，不修改活动窗口和排序。
- `wx search` 调用 `open_index`。后缀 `.efu` 走清单加载，其余输入走持久化快照。`--count` 在排序和分页前返回全部命中数。`--limit` 缩小输出，不保证整句查询只计算该数量。对日期或大小排序可能需要先分批展开属性。
- `wx live` 连接配置里的 `search.sock`。全局 `--index` 不会替它指定另一个正在运行的实例。要查询临时窗口，请给 CLI 提供与窗口 `--profile` 相同的 `EVERYTHING_PROFILE`。脚本诊断时先输出配置的别名，不在公共报告中打印用户路径。
- `wx watch` 是独立的维护进程。它和 GUI 同时维护相同的标准配置会争用 `instance.lock`。对另行命名的索引看 [monitor::writer](../../bridge/src/bin/monitor/mod.rs) 中的相邻锁文件分支。锁的有效性依赖打开的文件描述符，看到磁盘上有锁文件本身不能证明仍有写者。
- `wx bench` 将打开与查询分开，单进程、按查询预热。它适合探查解析与匹配的变化。不能直接拿它的数字与打开 GUI 到可交互、输入到首次绘制或带排序导出的墙钟时间进行倍数比较。

### 6.3 本地 JSON 协议

[ipc.rs](../../bridge/src/ipc.rs) 中的 `CURRENT` 保存活动状态的弱引用，监听器不会保活过去的索引。句柄尚未绑定或正在更换时，连接成功仍可能得到「索引尚未就绪」。客户端应先处理退出码和状态。可以短暂、有界地等待此状态，不能把所有错误都作为空数组吞掉。

每次连接发一行 UTF-8 JSON，以换行结束，包含行尾的请求长度最多 65,536 字节。`Lookup` 默认空查询、空范围、不区分大小写、零匹配位和零偏移，未指定上限时取 100，最多 4,096。下面是请求体示意。

```json
{"query":"folder: exact:Coding","folder":"","case":false,"flags":0,"offset":0,"limit":8}
```

接收端查 `configured_search`，取偏移和页长后通过 `output_rows` 输出。响应对象含 `status`、`total`、`offset` 和 `results`。一页有 8 行且 `total` 为 300 时仍有后续数据。翻页会重新执行查询，跨请求没有冻结同一代结果的保证。对可重复导出，使用固定快照或当前代次的原生导出入口。对于不需要自写协议的客户端，直接调用 `wx live` 可以少维护一套行协议和报错约定。

## 7. 导出、共享与网络边界

[export.rs](../../bridge/src/export.rs) 的 `cn_export_results` 在锁内核对结果代次，并拒绝与已登记的 `loaded_from` 或 `checkpoint` 相同的目标路径。它先写入目标父目录内的临时文件，成功后再替换目标。[cn_engine_open_scoped](../../bridge/src/lib.rs) 的 EFU 分支创建状态后提前返回，没有登记 `loaded_from`。**导出清单时请选择全新路径，切勿选回原始 EFU**。只读查询模式不能保证导出不会覆盖原清单。CLI 的标准输出则由调用方决定去向。Shell 重定向可能在程序启动前截断已有文件，样例输出一律指向新临时文件。

| 输出场景 | 选择 | 校验重点 |
| --- | --- | --- |
| 供脚本读取的结构化结果 | JSON 数组或 JSONL | 区分缺失、零、目录、字符串中的引号与非 ASCII |
| 跨系统搬运离线清单 | EFU | 五列、CSV 引号、FILETIME、相同完整路径合并、虚拟祖先不泄漏到结果 |
| 逐项传输任意文件名 | NUL 分隔 | 解析零字节，保持文件名内的换行和空格 |
| 播放列表、表格或文本 | M3U、CSV、TXT | 目标应用如何理解路径、引号和目录，是否需要属性 |

HTTP 服务的 HTML 在 [search.html](../../bridge/src/service/search.html)，搜索适配在 [http.rs](../../bridge/src/service/http.rs)。[ETP](../../bridge/src/service/etp.rs)、[传输支持](../../bridge/src/service/ftp.rs) 与[远端客户端](../../bridge/src/bin/remote/client.rs) 有不同的职责。手册中的兼容目标按本项目已经验证的子集解释，勿把单个协议用例通过写成对所有 Windows 版本完全等价。

维护时把三件事分开记录。第一，服务从哪个索引产生搜索结果，哪些文件名能被查询到。第二，监听地址、访问条件由谁配置。第三，是否明确选择了下载根，读文件时是否继续沿用已打开的共享目录句柄和隐私检查。缩小下载根不会自动从索引中移除其他名称。开发演示只用合成索引、回环地址和临时目录。现有 [互换测试](../../Tests/interchange.py) 提供受控服务生命周期，避免向外共享任何私人资料。具体支持边界见[兼容清单](../COMPATIBILITY.md)。

## 8. 一个完整改动示例，给表格增加派生列

假设需求是「在结果中显示文件所在的上一级文件夹名」。先用手算样本写验收。`C:\Demo\Desktop\Coding\taoan.swift` 的上级是 `Coding`，盘符根、本地根、合法含反斜杠的本地文件名、同名不同目录和 EFU 都要分别定义。

1. 先看 [DisplayPath](../../Sources/EverythingMacNative/DisplayPath.swift) 的已有解析与 [ResultsTable](../../Sources/EverythingMacNative/ResultsTable.swift) 的复用方式。这个需求若只展示已返回路径的局部信息，不必新增 C 字段，更无需让每次滚动查询磁盘。
2. 若进一步要求按这个字段在整个结果集排序，需要引擎支持。只排序屏幕上的 128 行会造成跨页逆序。追踪 `SortKeyPayload`、`SortColumn`、保存偏好、旧键降级、默认方向和并列顺序。先确认现有的完整路径排序是否已满足真实意图。
3. 若新增依赖元数据的列，先定义未知值、缺失值和离线清单行为。确认何时请求可见属性。引擎序列化、Swift `Row`、单元格、辅助功能、宽度保存、列隐藏和导出格式要按需求逐一评估。不要为了 UI 展示无条件改变既有 EFU 五列。
4. 用同一清单对照过去和当前版本，比较所有有序结果。若新增排序是明确的新语义，则将旧排序验证与新排序的手工期望分开。快速改查询、切标签和中途替换索引，旧页面不得回填。最后检查最窄窗口、辅助功能和选中后操作的身份。

交接时明确写出「保持兼容的入口」「有意改变的行为」「没有测试的入口」。一个入口的成功只能说明该入口的调用链通了。
