# Rust 搜索引擎开发手册

[手册目录](README.md) · [任务路线](routes.json)

从一个可重复的查询开始。先确认输入对应哪些节点，再看它们在表格里的位置。一次「没搜到」可能指结果集缺项、目标排在几千行后、分页拿到过期代次，也可能是窗口和命令行打开了不同的数据。每种情况要改的代码都不同。

本章讲一份已打开的索引如何回答查询。构建环境与隔离配置见 [AI 开发指南](../AGENT_GUIDE.md)，面向用户的语法见 [查询范例](../EXAMPLES.md) 和 [使用手册](../USER_GUIDE.md)，跨平台差异见 [兼容性清单](../COMPATIBILITY.md)。下文的阈值来自当前源码，供改代码前定位和复算。改阈值时一起更新相应说明。

| 拿到的任务 | 直接跳到 | 第一份证据 |
| --- | --- | --- |
| 同样的字在两个入口结果不同 | [入口](#入口) | 同一快照、实际查询参数和完整路径 |
| 路径、空格、正则或否定搜不对 | [语法](#语法) · [路径](#路径) | 解析树、优化树、每层候选 |
| 新加一个过滤器或优化慢查询 | [候选集](#候选集) · [执行计划](#执行计划) · [属性与缺值](#属性与缺值) | 旧求值器逐项输出，包含错误分支 |
| 文件夹位置太靠后 | [相关性](#相关性) | 同一集合的自然顺序、自动顺序、相关性顺序 |
| 切换排序、翻页、改名后错行 | [列排序](#列排序) · [分页与身份](#分页与身份) | 查询代次、索引实例、节点身份及页边界 |
| 连续输入时偶发漏项或回退卡顿 | [连续输入与取消](#连续输入与取消) | 每次键入的独立完整查询结果和同一实例的连续结果 |
| 交付性能优化 | [重构与验收](#重构与验收) | 有序差分、实际分支、耗时和内存的测量口径 |

## 入口

### 第一步，冻结一次查询

给缺陷记录一行完整输入。包括索引来源和时间、主查询、目录查询、类型分类、大小写、匹配开关、窗口隐藏路径、排序键和方向、请求代次、页起点。保留引号、尾斜杠、空格以及 Unicode 码点。遇到同名项，预期结果要写全路径。涉及文件列表时另存一份合成 EFU，保留空列、原始斜杠和引号。

| 入口 | 实现 | 对照时容易漏掉的差异 |
| --- | --- | --- |
| 窗口 | [Engine.swift](../../Sources/EverythingMacNative/Engine.swift) → [NativeIndex.swift](../../Sources/EverythingMacNative/NativeIndex.swift) → [C 头文件](../../Sources/CNative/include/everything_mac_native.h) → [cn_search_ex](../../bridge/src/lib.rs) | 先核对窗口实际提交的文本、分类、目录与隐藏项。引擎保留上一批已发布结果，连续输入可以沿用候选 |
| `wx --index … search` | [cli.rs](../../bridge/src/cli.rs) 的 `Action::Search` 与 `search_modes` | 打开指定快照或清单。无显式排序时保留求值顺序。重现相关性必须加 `--sort relevance`。`--count` 在排序、偏移和限制之前返回 |
| `wx live` | [ipc.rs](../../bridge/src/ipc.rs) | 走运行中配置的套接字，提交自身的查询、目录、大小写和分页参数。不能假定它在读取屏幕上的选区、隐藏项和排序。单次最多取 4096 条 |
| HTTP / ETP | [service/mod.rs](../../bridge/src/service/mod.rs) 和对应协议实现 | 先确认服务实际打开何种索引，再核对协议参数。`sort` 接受的列名与 GUI 枚举不同，协议分页也有自己的约定 |

静态索引适合隔离语法和排序，持续运行的实例才适合验证退格复用、索引变化、代次和取消。每次重启 `wx search` 都从头开始，测不出窗口退格缓存是否有效。需要排查窗口时先在桥接层取得它实际收到的查询，尤其注意书签宏已展开的情况。

### 第二步，准备能手算的对照

下面只在新建的临时目录里造数据。先按[构建步骤](../AGENT_GUIDE.md)准备应用，在仓库根目录运行。数据只含 ASCII 名称，以下默认不区分大小写。用子目录 `Desktop` 表达路径结构，不需要把测试文件放到用户桌面。

```sh
lab=$(mktemp -d /private/tmp/everything-query.XXXXXXXX)
wx="$PWD/build/Everything.app/Contents/MacOS/wx"
root="$lab/tree"
mkdir -p "$root/Desktop/Coding/sub" "$root/Desktop/Coding-old" "$root/Other/Coding"
printf 'abc' > "$root/Desktop/Coding/taoan.md"
printf 'abcd' > "$root/Desktop/Coding/sub/taoan.txt"
printf 'abc' > "$root/Desktop/Coding-old/taoan.md"
printf 'abc' > "$root/Other/Coding/taoan.md"
printf 'x' > "$root/Other/Coding.txt"
"$wx" --index "$lab/query.db" scan "$root"
query_fixture() { "$wx" --index "$lab/query.db" search "$@"; }
query_fixture 'desktop/coding/taoan' -f json
query_fixture 'desktop/coding/**/taoan' --sort path
query_fixture 'folder: exact:Coding' --sort path
query_fixture 'coding' --sort relevance
query_fixture 'taoan' --folder 'desktop/coding/' --sort path
query_fixture 'ext:md size:3' --count
```

预期可由目录树推导。第一条只有 `Desktop/Coding/taoan.md`。第二条再包含更深一层的 `sub/taoan.txt`。第三条恰好两个 `Coding` 目录。第四条中这两个目录排在 `Coding.txt` 与 `Coding-old` 前面。第五条限定的是命中目录的后代，两条与第二条一致。最后一条是三个 3 字节的 Markdown 文件。这里的 `Desktop` 是普通测试目录，不能据此判断真正个人目录的额外优先级。

## 语法

### 第三步，保留原文、语法树和优化树

先读 [parse_query 与 optimize_query](../../engine/everything-mac-syntax/src/lib.rs)，再跟到 [SearchCache::search_with_query_line_transform_base](../../engine/search-cache/src/cache.rs)。普通查询的处理顺序如下，整行正则另有入口。

```text
parse_query(line)
→ expand_query_home_dirs
→ strip_query_quotes
→ 从此处的表达式抽取高亮词，再扩展规范化拼写
→ 按调用方需要添加目录类型约束、分类或匹配模式
→ optimize_query
→ evaluate_expr(expr, base, options, token)
→ 上层移除不可展示的结构祖先
```

1. `Parser::parse_and` 调用 `parse_or`，再进入 `parse_not`。由紧到松是 **NOT、OR、AND**。所以 `a b | c` 等价于 `a (b | c)`。要表达另一种关系就写 `(a b) | c`。空白隐含 AND，英文关键字在边界处按 ASCII 忽略大小写判定。叠加的否定取奇偶，`()` 和 `<>` 支持分组。引号让有空格的词保留为同一个词，精确文件名用 `exact:`。
2. `Expr::Empty` 在求值时表示当前全集。优化器会展平同类 AND、OR，移掉 AND 中的空项，OR 中出现空项时整组变为 `Empty`。例如末尾仍在输入的 `a |` 可以匹配当前全集。缺少闭引号或闭括号则可能直接报解析错误。切勿把这几种编辑中间态合并成零结果。
3. 识别过滤器靠 `FilterKind::from_name` 和单独的 `regex` 分支。`FilterArgument` 同时保留 `raw` 和 `kind`。`classify_argument` 依次判断分号列表、比较、范围、短语、裸值。引号中的分号与未加引号的分隔符有区别。语法能形成参数只表明分类成功，接受哪些单位、范围和空值还要看求值器。
4. [query_preprocessor.rs](../../engine/search-cache/src/query_preprocessor.rs) 在去引号前处理主目录标记。普通词里引号外、后接分隔符或位于词尾的 `~` 可以展开。正则文本保留自己的规则。`parent:` 和 `infolder:` 的路径定位另外有主目录与 Finder 路径回退，不能用普通词的预处理结果推断所有过滤器。
5. [highlight.rs](../../engine/search-cache/src/highlight.rs) 的收集器处理末段字面量、列表和短语，忽略正则项、范围和比较，遍历时也进入 NOT。先小写并通过 `BTreeSet` 去重，后续扩展规范化拼写。相关性有另一套正向词收集规则。修改高亮时同时核对否定、路径末段、通配符和目录框，不要拿着色范围做排序依据。

### 第四步，确认匹配开关改写了什么

[cache/modes.rs](../../engine/search-cache/src/cache/modes.rs) 的 `configured_search` 编排匹配模式。大小写独立传入 `SearchOptions.case_insensitive`，CLI 和 C 入口会把正向的 `case` 或 `case_sensitive` 取反。位掩码可在 `cli.rs::flags` 对照。

| 位值 | CLI 开关 | 对普通文本的作用 |
| --- | --- | --- |
| 1 | `--match-path` | 把文本谓词放到整条路径上判定，父目录名也能让后代命中 |
| 2 | `--whole-word` | 在正则外加词边界，检查标点、下划线和中英文相邻时的实际边界 |
| 4 | `--regex` | 直接把整个输入当作正则，跳过普通布尔解析与普通高亮词收集 |
| 8 | `--ignore-diacritics` | 经 NFD 分解后去掉组合标记，再匹配相应文本 |

普通语法中的 `regex:^IMG_ ext:jpg` 是两个条件。打开整行正则后，空格和后面的 `ext:jpg` 都在模式里。非整行正则时，`apply_to_words` 递归变换普通词和正则词，保留类型、日期等有独立语义的过滤器。带斜杠的普通词在未开整路径模式时可走 `SegmentedPath`，使全词或变音符处理落在各段。分类和目录有自己的求值阶段，不要把三个输入框拼成一个字符串交给正则。

## 路径

### 第五步，先分段再匹配

[query_segmentation](../../engine/query-segmentation/src/lib.rs) 解析斜杠边界。[segment.rs](../../engine/search-cache/src/segment.rs) 把具体段编成普通、正则或带规范化的匹配器。[query.rs](../../engine/search-cache/src/query.rs) 的 `execute_matchers` 推进节点集合。下表适用于普通词的分段语义。

| 输入 | 约束 |
| --- | --- |
| `report` | 名称含有指定片段 |
| `/report` | 名称以该片段开头 |
| `report/` | 名称以该片段结尾 |
| `/report/` | 整个名称相等 |
| `desktop/coding/taoan` | 首段后缀、中段精确、末段前缀，逐层直接相邻 |
| `desktop/*/taoan` | 中间恰好一层任意名称 |
| `desktop/**/taoan` | 最后一个匹配在首段的后代中，允许直接子项 |
| `report-??.md` | 有通配符的具体段按整段锚定，用完整模式核验 |

开头的斜杠决定首段边界，单独用它无法证明这个目录就是磁盘根下的子目录。末尾斜杠决定末段边界，也不保证结果类型是目录。纯斜杠、去掉两端斜杠后仍有连续分隔符的词会生成空段列表，普通词求值会报无法处理。不要在搜索框中无差别调用文件系统路径标准化，它会抹掉这些语义。

按上面的夹具手算 `desktop/coding/taoan`。首段找到以 `desktop` 结尾的节点，随后只保留直接子项中完整名称为 `coding` 的节点，`Coding-old` 在这里淘汰。最后只在这些父节点的直接子项中找以 `taoan` 开头的名字，`sub` 下的文件不会出现。`**` 把下一步从直接子项改成后代搜索，末尾的 `**` 则收集后代。遇到 `bar/emm/bar/foo` 这样的重叠起点，`bar/**/foo` 只能输出一次。检查 `all_subnodes_once` 与 `dedup_in_place` 的首次出现顺序。

以下四个入口解决不同问题。

- `parent:` 用目标节点的直接子项。`infolder:` 取全部后代。已有候选时内层用交集保留传入顺序。`query_folder` 先在索引中找，再按数据源处理可能的别名。受策略排除的本地路径可返回空集合，一般未找到的路径会报错。
- `nosubfolders:` 单独查目标，检查它必须是目录，只返回父节点等于目标的非目录项。不要通过替换字符串让它继承另一个过滤器的错误处理。
- `path:project` 在没有基集、没有斜杠且符合字面量条件时，可先用名字索引定位组件，再覆盖其子树。碰到有孩子的节点时用位图收集覆盖范围，按全局顺序取回真实结果。带分隔符、通配符或其他复杂约束时要跟到 [evaluate_extended](../../engine/search-cache/src/query/extended.rs) 的完整路径验证。
- 目录框是查询表达式。无分类、无额外开关时，`search_query_with_options` 区分目录框单独激活和两个框同时激活。单独激活时 `require_folder_expr` 加上目录约束，两个框同时激活则先找目录，用其去重后代做主查询的基集。直接构造 `SearchQuery` 要区分 `None`、`Some("")` 与仅有空格的字符串。`configured_search` 还会依据分类和开关选分支，因此调用测试要覆盖实际入口。

### 第六步，区分三种文本变化

规范等价、忽略大小写、去变音符分别设计测试。普通分段匹配的 `is_normalization_inert` 对 ASCII 或同时通过 NFC、NFD 快速检查的文本省掉额外工作。其他文本可生成原文、NFC、NFD 的不同拼写，正则分支可使用原模式与 NFC 模式。应在叶子匹配器上处理等价拼写，否则把整个否定表达式分别执行再求并集，会把本该排除的某种拼写重新收进来。

建议把 `Café`、`Cafe` 加 U+0301、`Cafe`、`K`、`K`、`ſ`、`s`、`İ` 放入同一份夹具。分别查裸词、`exact:`、路径、全词、去变音符及否定，按各自的实际匹配器建立期望。`literal_name_matcher` 在非 ASCII 路径组件上先分解再比较，避免忽略大小写时丢失点号。显式过滤器还有各自的正则构造过程，不能把任一入口的规范化行为推广到所有入口。

## 候选集

### 第七步，沿着名字找到节点

先画出一个查询会访问的结构。查询过程中的大多数容器保存 ID，页面需要路径时才有理由展开节点。设 `N` 为当前活节点数，`U` 为不同名称数，`B` 为候选数，`H` 为某个集合实际用到的最高槽号，`M` 为最终命中数。索引中可能有孔，`H + 1` 和 `N` 不能互换。

| 结构 | 职责与约束 |
| --- | --- |
| [SlabIndex](../../engine/search-cache/src/slab.rs) 和 [SlabNode](../../engine/search-cache/src/slab_node.rs) | ID 是透明包装的 `u32`，最大值预留给无父节点等可选值。节点有共享名字、父 ID、子 ID 列表和紧凑元数据。删除后槽位可复用 |
| [NameMap](../../engine/search-cache/src/name_map.rs) | 有序名称字典，每块上限 256 个条目。先用块尾二分定位，再在块内查找。键为 `Box<str>`，搬动条目时不搬动它指向的文字。节点借用名字，修改字典所有权前要查清最后一个使用者何时移除 |
| [NameIndex 与 SortedSlabIndices](../../engine/search-cache/src/name_index.rs) | 一个名称对应一组路径有序的节点 ID，称为倒排列表。`Postings` 为空、内联单项或多项 `ThinVec`。同名文件很多时字符串只需判断一次，命中后还要展开所有对应节点 |
| [NodeSet](../../engine/search-cache/src/node_set.rs) | 每槽一位。擅长交差集、覆盖标记和保留首次出现的去重。它不表达原始顺序，保序操作仍要沿原向量遍历 |
| [SearchCache](../../engine/search-cache/src/cache.rs) | 汇合文件节点、名称索引、列排序、清单信息、严格祖先和节点代次。空搜索也要过滤不应显示的结构节点 |

举例，真实命中有 `A/notes.txt` 和 `B/notes.txt`。字典里只有一个 `notes.txt` 的键，倒排列表有两个槽号。若基集只包含第二个，命中了这个名字仍须检查每个槽号是否在基集内。仅凭名字去重会吞掉一行，仅凭名字展开全部槽号又会越出范围。

`NodeSet` 装下非空集合至少需要 `8 × (floor(H/64) + 1)` 字节的位数组有效长度。最高 ID 为 4,999,999 时是 625,000 字节。若只有一个命中却在这样高的槽位，成本仍然相同。五百万个连续 `SlabIndex` 则需要 20,000,000 字节的有效载荷。以上只由类型和长度推算，不含容量冗余、线程中间结果、路径、分配器和应用其他部分，不能当作进程 RSS。

### 第八步，找到实际缩小范围的分支

1. **精确值与前缀。** `match_initial_segment` 对普通精确段可直接取倒排列表，普通前缀从字典下界向后扫，遇到第一个不再具有该前缀的键即停。无基集的 `exact:` 或 `startswith:` 可进入 `NameIndex::literal_nodes`。字面量查找条件是非空、最多 256 个 UTF-8 字节、没有 `*` 或 `?`，上层另有语义限制。超过阈值应回到通用求值。
2. **忽略大小写的范围查找。** 对转义后的字面量，`regex-syntax` 给出 Unicode 简单大小写类。递归枚举时先检查字典中是否存在当前前缀，空分支立即返回。初始预算 1024 是递归访问次数，和命中数无关。预算耗尽、表达式结构不适用或通配范围太密时，舍弃局部结果并在仍有效时回到完整正则扫描。取消要直接结束，不能再启动慢路径。
3. **通配符的固定开头。** 无基集、单个可直接使用的正则具体段、没有斜杠、第一处通配符前至少三个字节且满足字面量条件时，可先定位范围。例如 `Report-01*.pdf` 用 `Report-01` 定位，再让完整模式检查每个名字。固定开头永远无法证明后缀匹配。`dense_prefix` 从起始块向后约四分之一字典块检查前缀是否仍在延续，范围过宽时用并行扫描。带规范化的匹配器可能命中原始字节范围之外的拼写，不能强塞进该分支。
4. **子串的块级排除。** `Block::pairs` 按需创建 2048 位的摘要。对相邻两个字节分别做 ASCII 小写转换，以 `(a × 67 + b) & 2047` 选位。查询至多取八个可证明必要的字节对。任一必要位缺失就能跳过整块，全部存在仍要执行原匹配器。不同名字贡献的位、哈希冲突、删除遗留的位都可能让块通过。插入新名字时已存在的摘要须补位，否则会漏搜。忽略大小写时为 Kelvin 符号和长 s 等 Unicode 变体放宽必要条件，具体规则见 `required_pairs`。
5. **保序并行。** `scan_blocks` 以 `max(1, ceil(块数 / (4 × Rayon 线程数)))` 为每组块数，按范围懒建匹配器，收集各组后按原顺序拼接。纯过滤函数 `filter_nodes` 的块是 16,384 个节点，较小输入可串行处理。不能按工作线程完成的先后顺序拼结果。另要量首次创建摘要与复用摘要的不同成本。
6. **小基集直接匹配。** 当 `B ≤ U` 且是适合的单段时，`match_candidates` 只判断候选名称，把命中的 ID 标入位图，命中的名称排序去重，再按这些名称的倒排列表还原全局名称与路径顺序。普通精确段走直接查表，复杂路径往往先全局匹配再交集。正则也有小基集分支。即使 `B` 很小，若某个常见名称有大量同名节点，遍历倒排列表依然可能昂贵。

粗算两种代价。设 `K` 是小基集中通过匹配的条数，`P` 是这些不同命中名字所对应的全局倒排长度之和。小基集分支需要检查 `B` 个名字、给 `K` 个名字排序去重、遍历 `P` 项并访问位图。全局分支可能要判断最多 `U` 个不同名字再展开倒排。两者都受字符串长度、块摘要命中率和同名密度影响。要降低阈值，先测「名字高度重复」和「每个名字唯一」两组数据，不能只看 `B/N`。

## 执行计划

### 第九步，跟踪当前全集与顺序

`evaluate_expr` 返回 `Result<Option<Vec<SlabIndex>>>`。`Err` 携带错误，`Ok(None)` 传递取消，`Ok(Some(vec![]))` 表示成功但无命中。传入的 `base: Option<&Vec<_>>` 含义又不同，`None` 表示未限定全集，`Some(空向量)` 表示已限定到空范围。后者若误走全局搜索，目录筛选会悄悄失效。

```text
AND  当前 = 初始基集
     顺序执行每项，后项用前项的结果作为基集
OR   每个分支都从同一个初始基集出发，按分支顺序追加首次出现的 ID
NOT  以当前基集或可展示全集为左侧，减去在同一基集内求出的内部表达式
空项  返回当前基集或可展示全集
```

例如当前范围只有 `[A.md, B.txt, C.md]`，范围外另有 `D.txt`。查询 `!ext:md` 的差集只能剩下 `B.txt`。若改成 `ext:txt | exact:A.md`，左分支先贡献 `B.txt`，右分支再贡献 `A.md`。后续应用显式排序可能改变这个顺序，但不能把 `D.txt` 加进来。`intersect_in_place` 和 `difference_in_place` 用右侧位图保留左侧顺序。交换左右两边会改变可观察顺序。

`reorder_by_priority` 在同一 AND 内按下表稳定重排。处于不同优先级的项会换位，同级保持相对顺序。NOT、OR 可以包裹很贵的子表达式，不保证其中所有磁盘读取都最后执行。

| 优先级 | 表达式 |
| --- | --- |
| 0 | `infolder:`、`parent:` |
| 1 | 非过滤器表达式，含词、正则、复合逻辑 |
| 2 | 普通过滤器，含文件类型、扩展名、大小、日期及多数扩展过滤器 |
| 3 | `FilterKind::Property` |
| 4 | 正文及指定编码的正文匹配 |
| 5 | 重复、唯一、按组取代表等依赖候选全集的操作 |

例如 `dupe:name content:会议 ext:md report` 先查 `report`，再筛 Markdown、核验内容，最后在剩余候选内分组。若两份同名文件只有一份正文含「会议」，最终无重复项。把分组移到内容筛选之前会错误地保留一份。相反，`size:>1MB ext:md` 的两项同级，不能宣称引擎一定先查扩展名。需要主动减小元数据读取面时，直接用 `ext:md size:>1MB` 做对照。

### 第十步，核对分类优化是否保留语义

`configured_search` 对 `doc:`、`pic:`、`audio:`、`video:`、`zip:`、`type:code`、`ext:app` 提供选择性估计。没有目录条件且使用普通模式或仅开启模糊模式时，`selective_filename` 会检查表达式形态、规范化、路径字符、字面量长度等。对普通词取首个通配符前的固定部分，也识别部分精确或前缀过滤器。最多抽取 61 个槽位，跳过不存在的节点。当 `hits × 8 < seen` 时，可将名字放在分类之前求值。假设有效样本 61 个，命中 7 个可以通过，8 个就不会通过。估计只决定先查哪一项，任何抽样偏差都不应改变最终结果或高亮。

文件夹分类另有单词优先、再检查目录类型的分支。`evaluate_and` 也处理未限定范围时裸 `file:` 或 `folder:` 后跟字面精确或前缀条件的组合。不能把它扩大成任意过滤器互换。修改时用 [modes.rs 中的差分测试](../../engine/search-cache/src/cache/modes.rs) 对比原计划，同时检查普通文件、同扩展名目录、应用包、清单结构祖先和大小写开关。

## 属性与缺值

### 第十一步，把未知、不可用、零和目录分开

- **类型。** `evaluate_type_filter` 以目录类型提示判断文件夹，其他类型按非目录处理。因此符号链接不一定等于普通文件，正文读取有更严格的检查。`filter_by_extension` 可以匹配文件或 [packages.rs](../../engine/search-cache/src/packages.rs) 认可的包目录，例如 `Report.app`。普通目录 `Report.txt` 不会只因后缀进入 `ext:txt`，只叫 `.app` 的目录也没有合格的主名。
- **名称和层级。** `len:` 使用 UTF-16 编码单元数，一个补充平面字符通常占两个单元。`empty:` 关注目录的已索引孩子，不能据此断言磁盘上没有未纳入范围的内容。`child:` 等匹配子项但返回满足条件的父项。
- **本地大小。** [StateTypeSize](../../engine/search-cache/src/type_and_size.rs) 将状态和类型各占两位，低 60 位存逻辑大小，超过上限时截到最大可表示值。已知目录的大小比较键是 -1，未知数值排序用 `i64::MIN`。零字节的普通文件有真实值 0。`size:` 的本地分支要求普通文件且有可读元数据。KB 与 KiB 同为 1024 字节，数值先乘单位再四舍五入，`1.5KB` 是 1536 字节，双点范围的两端都包含在内。
- **日期。** `DateContext::capture` 取得日期上下文，`day_bounds` 从当地零点算到次日零点前一秒。不能在跨夏令时的测试里固定加 86,400 秒。`dm:` 对应修改时间，`dc:` 对应这里命名为 `ctime` 的创建时间。紧凑时间存为非零 `u32` 秒，缺失或无法转换时取不到值。缺日期的行无法通过要求存在日期的比较，但对整个谓词取反要按全集做差。
- **读取状态。** [SlabNodeMetadataCompact](../../engine/search-cache/src/slab_node.rs) 区分尚未读取、已读取和不可访问。`load_missing_metadata` 先收集尚未读取的候选，再并行调用 `symlink_metadata`，将已取得的状态写回，并通知排序结构。再次筛选不会让已知不可访问的节点反复读取。即使查询最后取消，已取得的属性也可能留下，桥接层用 `take_metadata_loaded` 决定是否标记索引有未保存变动。
- **按需属性。** [properties.rs](../../engine/search-cache/src/query/properties.rs) 分开处理访问时间、inode、宽高和其他系统属性。系统属性可能不存在或无法解析，不能把未知宽高当作零。新增属性要声明是否适用于离线目录、如何比较、缺值如何处理，以及每个候选是否会产生系统调用。

### 第十二步，单独核对 EFU 与昂贵谓词

[file_list.rs](../../engine/search-cache/src/file_list.rs) 的 `CatalogEntry` 存原始文件名、可选大小、时间、属性及目录标记。内部用 `virtual_path` 把 Windows 盘符、反斜杠、共享路径等映射到可遍历的节点结构。只有清单记录对应真实输出行。若清单只有 `C:\A\B\notes.txt`，中间目录仍可让分段路径命中这条记录，但 `A` 和 `B` 不会凭空成为两条目录结果。自定义本地根之上的严格祖先也需保留到路径求值结束。`exclude_strict_ancestors` 在展示边界屏蔽这些结构节点。

尤其注意两种表示之间的差别。清单中空的 Size 列保存为 `None`，而创建内部紧凑节点时用默认 0 填充大小。`evaluate_size_filter` 在清单上回查原始行，所以 `size:0` 应只选真实的零值。`cn_rows` 也从清单取回可选逻辑大小，分配大小为空。静态排序和重复项分组有使用紧凑值的路径，不能先验假定它们与原始空列完全等价。若任务涉及空列，分别断言筛选、排序、分组、分页与导出。FILETIME 原始值保留在清单，紧凑比较用换算后的秒值，亚秒差异不必然保留在比较键里。

[extended.rs](../../engine/search-cache/src/query/extended.rs) 中的 `regular_file` 用 `O_NOFOLLOW | O_NONBLOCK` 打开，再检查已打开句柄的文件类型。正文和摘要沿用它。不要用先判断路径、稍后重新按路径读取的两步替代。离线清单上的正文、依赖实际文件的摘要和本机属性有报错分支，不能把清单路径当成本机路径尝试读取。

- `scan_content` 按块读，保留的重叠长度为 UTF-16 模式字节数和 UTF-8 查询字节数四倍中的较大者。默认正文检查 UTF-8 字节正则和 UTF-16 小端字节序列，指定编码时按相应分支处理。UTF-16 字节查找与 UTF-8 正则的大小写行为不同。把命中放在 65,536 字节附近并跨过缓冲边界，参见 [wanxun_functions.rs](../../engine/search-cache/tests/wanxun_functions.rs)。
- `duplicates` 从候选生成键向量，按名称、大小、时间、属性、扩展名、父路径或摘要等分组。普通分组缺关键值时不会生成完整键。`dupe:` 保留多成员组，`unique:` 取单成员组，`distinct:` 取每组第一个，再按候选顺序输出。变更候选顺序可能改变代表行。
- 需要 SHA-256 时先按普通文件的大小计数。大小只出现一次的文件无需读取内容即可排除出重复组，唯一和去重分支另行保留这类项。同尺寸候选才继续读取计算摘要。热点在实际读取的总字节数、设备速度和候选规模，不能拿纯名字查询的吞吐估算它。

## 模糊文件名

**先判断词项。** `configured_search` 在展开主目录后、去掉双引号前调用 [fuzzy::prepare](../../engine/search-cache/src/cache/fuzzy.rs)。它只把 AND、OR 树中的正向裸词改成内部 `FuzzyName` 谓词。负项、双引号、路径分隔符、通配符和显式过滤器保持既有含义。`folder: cdng` 能找 Coding，`folder: "cdng"` 要求四个字母相邻。正则、完整路径和完整词与该位互斥。目录框仍限定范围。

**先拒绝不可能的名字，再给命中打分。** [fzf 的算法实现](https://github.com/junegunn/fzf/blob/master/src/algo/algo.go) 同时提供线性扫描和动态规划。这里选择与 V1 思路类似的顺序扫描与反向收紧。在名称字典上并行扫描，一旦输入中的某个字符找不到就结束。ASCII 可走字节比较，其他名称先核对规范等价，按需忽略变音符号。命中才展开原有名称对应的文件 ID。没有第二份索引、外部进程或按文件名长度乘查询长度分配的矩阵。

**按相关性时才计算分数。** 正向找到最早可用结束点，再向回收紧开始位置。完整名称得 240 分，完整主文件名得 232 分，前缀优于中段连续命中。其余按间距、断开次数、起点、单词边界和驼峰边界调整。短词还会检查后方更完整的连续片段。多词取各词得分平均值，完整名称仍有常用目录加分。分数写入一字节桶，桶内沿用 ID 次序。超长输入同样可以命中，但不对所有可能窗口做全局最优比对。这个取舍优先保证整表查询时的响应。

**复测。** 对本手册的十项清单运行 `wx -i docs/handbook/example.efu search 'folder: cdng' --fuzzy`，应得到三个目录。去掉开关或给 cdng 加双引号应得到零项。用 `Tests/handbook.py --wx` 按仓库实际清单路径自动验证。参考 [fzf 的匹配缓存](https://github.com/junegunn/fzf/blob/master/src/cache.go)，这里把重用范围限制在能证明兼容的当前输入链。

## 相关性

### 第十三步，先证明集合相同，再看谁排在前面

[cache/relevance.rs](../../engine/search-cache/src/cache/relevance.rs) 的 `sort_relevant` 只重排已命中的 ID。它读取索引名字，不为排名打开文件。少于两条、查询去空白后为空、整行正则、解析失败或没有正向词时保留传入次序。`collect_terms` 遍历 AND 和 OR，只取有用的正向名称证据，跳过否定和任意正则。带路径的词通常取去掉尾斜杠后的最后一个组件。仅因祖先路径匹配而进入结果的行，名字得分可以是零。

对不区分大小写的普通词 `report`，沿 `score_name` 和 `match_strength` 手算下面的例子。强度取适用的最佳位置。词内字符由字母数字或组合标记判定，这与某些正则词边界的定义有差别。

| 强度 | 示例 | 原因 |
| --- | --- | --- |
| 7 | `Report` | 整个名称相等 |
| 6 | `Report.pdf` | 命中从开头到最后一个非首位点号之前 |
| 5 | `Report-2026.pdf` | 从开头命中且右侧结束一个词 |
| 4 | `Old Report.pdf` | 不在开头，左右都有边界 |
| 3 | `Reports.pdf` | 从开头命中，右侧仍是词内字符 |
| 2 | `Old Reports.pdf` | 内部词的开头，右侧仍在词内 |
| 1 | `MyReport.pdf` | 其余内部命中 |
| 0 | `notes.txt` | 名字无命中，例如由 `path:report` 的父目录带入 |

`Reports Report.pdf` 的开头只值 3，后面的完整词值 4。ASCII 快捷判断 `ascii_prefix_strength` 只能提前确定 7、6、5 等已经足够强的结果，不能一遇前缀就停。对 `report.txt.zip` 也不能将第一个点号误认成最后一个点号。

简单单词使用 `rank_single_literal`。先算强度，只有 7 分才加同名目录优先级。已识别且纳入策略的个人目录按桌面、文稿、下载、影片、音乐、图片的顺序查找父节点，只有这些目录的直接子目录获得额外优先级。其他同名目录为 1，非目录为 0。若能解析到 `n` 个获准的标准父目录，它们的直接子目录依次得到 `n + 1` 至 2。只解析到桌面与图片时，两边的同名目录分别是 3 和 2。普通测试目录叫做 `Desktop` 并不会自动得到该待遇。

`FOLDER_SCORES` 取 `PERSONAL_FOLDERS.len() + 2`。1.1.7 有六个标准文件夹，每个强度有八个优先级槽，编码为 `强度 × 8 + 目录优先级`，共 64 种可能。以 `coding` 为例，真实桌面下的 `Coding` 目录在六个父目录均可解析时编码 63，其他普通目录下的同名文件夹为 57，同名文件为 56，`Coding.txt` 为 48。只有先进入候选集的行才参与。`order_literal_results` 以每行一个字节收集等级，统计区间后分配位置，同等级按节点 ID 升序。全体同分时直接排序 ID，省去第二份完整向量。分桶为线性工作量，同分组内部依然有排序成本。

复杂查询使用 `Score { matched_terms, phrase, strength }` 逐字段降序比较，最后按 ID 升序。首先比名字命中的词数，然后比短语强度，再比各词强度之和。顶层为全普通词的 AND 才可拼接空格生成短语，且各词都命中后才算短语强度。相邻节点若共享完全相同的名字引用，可以复用名字分数。数据量超过 16,384 时相关性有分块并行分支。ID 只适合作为这份索引里的确定性平局规则，重新建库后不保证同名项的 ID 沿用。

`Automatic` 另走 `promote_folders`。符合条件的简单词可以把精确同名目录移到前面，其余项保留原顺序。不要用自动顺序测试替代相关性测试。CLI 的 `--descending` 传给静态列排序，相关性走固定的高分优先分支。

## 列排序

### 第十四步，检查列映射、平局与复用

[bridge/src/sort.rs](../../bridge/src/sort.rs) 的 `SortKeyPayload::column` 把 GUI 的 `Size` 映射为 `AllocatedSize`，把 `LogicalSize` 映射为 `Size`。CLI 的 `--sort size` 对应逻辑大小。检查稀疏文件时，先确认测量的是哪一列。GUI 的大小列、查询 `size:` 和磁盘实际分配量可能给出不同顺序。CLI 会在逻辑大小和时间排序前以每批 1024 个 ID 展开元数据，滚动读取页面则避免同步触盘。

[sort_index.rs](../../engine/search-cache/src/sort_index.rs) 的 `Order.ids` 从排名映射到节点，`ranks` 从槽号反查排名。排序作用于完整匹配集，随后才取页。升序同名时目录先于非目录，再以全路径破平。数值列先比数值，再沿用名称、类型和路径顺序。未知值在升序先放入输出，降序把整个结果反转，包含平局次序。日期的有效时间和名字排名各占 32 位，可打包成一个整数排序。大小需要保留更大的数值域，使用元组键。

路径顺序要检查一个容易漏掉的反例。`/a`、`/a.txt`、`/a/x` 的路径字节升序正是这个次序，因为 `.` 在 `/` 之前。普通深度优先会先输出 `/a/x`。`path_order` 因此将目录端点和进入子树的前缀拆为两个事件，按带或不带尾分隔符的字节排序。该算法能避免为每一行预先构造完整路径。

`sort_results` 的分支可按下面顺序定位。这里的节点数是内部 `file_nodes.len()`，包含结构节点。

1. 零条或一条直接完成。结果数乘 32 严格小于节点数时视为稀疏。若还满足至多 4096 条且目标列没有已建顺序，就只排序本次结果。除完整路径列外，直接排序可把路径构造推迟到平局时。
2. 其他情况确保目标顺序可用。全量结果可复制现成顺序。稀疏结果按反向排名排序。较密结果先构造命中位图，再沿全量顺序输出。`search_empty_sorted` 有独立分支，复制完整顺序后还要排除结构祖先。
3. `retain_metadata_order` 在切换大范围数值列时可释放其他数值列的顺序，保留名字与路径。结构变化通过 `changed` 使相关顺序失效。纯大小与日期回填不会改变路径顺序，类型提示改变时才同时影响名称次序和名称修订号。
4. 小批变更由 `Order::update` 修复。名称和路径的脏 ID 超过 8192 个时标记重建，数值列阈值为 `max(8192, 当前顺序长度 / 8)`。阈值限制脏集合增长。对比变更前后，用同一份数据重新构造顺序作为独立基线。

例如内部有 131,072 个节点，4095 条满足稀疏条件，4096 条恰好等于三十二分之一，已不稀疏。要单独测试 4096 条的直接排序上限，把内部节点数增加到大于 131,072，再分别送入 4096、4097 条。还要确保目标列没有预建，否则根本没有经过待测分支。

## 连续输入与取消

### 第十五步，给缓存复用写出成立条件

[cn_search_ex](../../bridge/src/lib.rs) 只有在可证明新普通子串命中必定属于旧集合时，才可让 [refine_literal](../../engine/search-cache/src/query/refinement.rs) 检查旧 ID。例子是 `cod` → `codi` → `coding`。若中途切到全词，原先完整的 `cod` 与完整的 `coding` 可能互不包含。若新增 `| docs`，新结果还可能来自旧集合之外。

- 允许的查询为非空、最多 256 字节、只包含 ASCII 字母数字、点、下划线、连字符和 U+4E00 至 U+9FFF 范围内的汉字。要求 `flags` 为 0 或 16，不能有目录查询或静态列排序，分类限空、`folder:` 或引擎认可的扩展名分类。检查的是字节数，中文不能直接按字符个数估算。
- 还需上一代有效，大小写、排序键、分类和 `name_revision()` 一致。修订号由缓存实例和名称变化计数组成，结构或类型变化会让旧候选失效。隐藏项变化另由 [cn_set_omissions](../../bridge/src/export.rs) 清除字面量复用资格。以后增加影响命中的选项时，必须扩充这些条件或暂时禁用复用。
- 真正缩小候选还要求匹配模式相同，新串严格延长原串，且上次结果数不超过可展示总数的八分之一。若总数为 80,000，10,000 条可走收窄，10,001 条回完整路径。收窄保持传入顺序，之后仍要按这次输入重新执行查询相关的排序。
- 退格和往返切换都要求文本、模式及范围完全一致。首次从普通切到模糊时需要完整求值，不能从更窄的普通命中中筛选。成功发布时才转移旧缓冲，最多保存六份，每份 `capacity ≤ 4096` 个 ID。即使用隐藏项把几百万条压到几条，只看 `len` 也可能保留大分配。六份 ID 有效容量上界为 96 KiB，另有字符串和容器开销。退到旧前缀后丢弃其后分支，再输入另一后缀应重新求值。
- 字符白名单并不能描述整个语法。`can_refine_name` 还要求解析树是与输入完全相同的单一裸词。例如 `an` → `and` → `andy`、`no` → `not` → `note` 中间会遇到运算符，既不能从前缀收窄，也不能给下一步提供字面量候选。回归用例 `operator_edits_never_use_or_seed_filename_candidates` 同时覆盖普通和模糊模式。

### 第十六步，分清取消和过期

[search-cancel](../../engine/search-cancel/src/lib.rs) 维护搜索与扫描各自的原子版本。创建新搜索令牌推进搜索版本，`cn_cancel` 同样通过推进版本取消已在途的旧搜索。它的作用域是进程内这份库的搜索版本。并行测试两个独立引擎时，若都使用新搜索令牌就可能彼此取消，差分脚本用独立进程规避这一点。

`token.is_cancelled()` 的返回类型是 `Option<()>`，仍有效时得到 `Some(())`，取消时为 `None`。`is_cancelled_sparse(i)` 在计数为 65,536 的倍数时检查，包括 0。块循环常另做检查，读取文件的分支也有自己的检查频率。这是协作式取消，耗时的系统调用或一次排序期间不保证立刻返回。任何中断都不能把已经完成的前半段当作整批发布。

窗口在 `Model.changed()` 就推进代次，覆盖尚未提交搜索的输入延迟期，`submit()` 取得本次票号。Rust 的令牌帮助减少过时计算；窗口在回调验证代次，才能拒绝早已完成却晚到的回复。二者需要同时保留。失败时分别记录令牌是否仍有效、Rust 最后成功发布的 generation 和窗口正在期待的 generation。

## 分页与身份

### 第十七步，在正确的代次交付页面

[bridge/src/lib.rs](../../bridge/src/lib.rs) 的 `State.results` 保存整份有序 ID。成功查询以新向量替换旧向量，更新 generation，返回 `total`、高亮词和耗时。静态列排序可以在移除隐藏项前完成，相关性和自动目录提升在移除后应用。窗口随后通过 `cn_rows` 请求需要展开的片段。

- `cn_rows` 与 `cn_visit_rows` 共用 [page.rs](../../bridge/src/page.rs)，比较传入代次与引擎当前代次，不等则返回 `stale`。页尾以饱和加法处理，再按单页最多 256 条和总结果数裁剪。请求越过末尾可以成功返回空页，不能把这一页的长度当成新的总结果数。
- GUI 常规页长 128。以 257 条为例，正常三页长度为 128、128、1。直接用 C 接口请求 `start=0, count=300` 只能拿到 256 条，下一次应从实际返回条数继续。跨页测试至少记录 127、128、255、256 号行和越界起点。
- `expand_cached_file_nodes` 只展开已缓存的信息。行内 `index` 是当前顺序的位置，`id` 是槽号，`metadata_loaded` 表示该行已有读取状态或清单记录。它为真仍可能没有可用的时间或大小。将未知值展示为空时，不能把补充元数据的回调无条件写入同一行号。参见 [RowMetadata.swift](../../Sources/EverythingMacNative/RowMetadata.swift)。
- 选区跨排序、删除和重建时，用 `SearchCache::node_identity`、`is_current` 和缓存实例核实节点。槽号删除时 `SlotGenerations` 按需分配每页 1024 个计数的页并增加槽位代次。另一个缓存实例即便碰巧有相同的槽号和计数，也不能承接原文件动作。表格处理见 [ResultsTable.swift](../../Sources/EverythingMacNative/ResultsTable.swift)。
- 调用 C 接口后应先复制或解码 JSON，再且仅一次调用 `cn_buffer_free`。请求句柄等在途调用结束后才可 `cn_request_free`。引擎关闭前等串行队列上持有句柄的工作完成。解析失败、取消、过期和成功分支都要释放自己持有的缓冲。

若用户说「快速输入时先显示没有匹配」，把时间线拆成输入改变、提交、引擎完成、首屏页返回、首屏绘制。只在当前代次成功且总数为零时判断无匹配。旧查询的空页、用户刚改字后还在等待的状态和被取消的空向量都不满足这个条件。

## 重构与验收

### 第十八步，按改动选独立的参照

| 改动 | 源码中的参照与测试 |
| --- | --- |
| 改操作符或解析优先级 | [precedence_matrix.rs](../../engine/everything-mac-syntax/tests/precedence_matrix.rs)、[argument_classification.rs](../../engine/everything-mac-syntax/tests/argument_classification.rs)、[optimizer_metadata_tail.rs](../../engine/everything-mac-syntax/tests/optimizer_metadata_tail.rs)。先断言原树，再断言优化树和最终结果 |
| 改名字索引或字节摘要 | `name_index.rs` 中 `parallel_matching_equals_a_serial_scan_across_live_block_edits`、`literal_postings_match_the_original_regex_in_name_and_path_order`、`matching_falls_back_when_case_variants_are_too_dense`。串行参考保留原正则和原顺序 |
| 改目录或布尔基集 | `query.rs` 中 `scoped_results_preserve_global_order_and_semantics`、`scoped_results_follow_create_rename_delete`，以及 [parent_infolder_filters.rs](../../engine/search-cache/tests/parent_infolder_filters.rs)。补重叠目录和空基集 |
| 改日期、大小或文件读取 | [metadata_filters_tests.rs](../../engine/search-cache/tests/metadata_filters_tests.rs)、[interchange.py](../../Tests/interchange.py) 和 `bridge/src/lib.rs` 中 `disk_size_rows_and_sort_use_allocation_while_size_queries_stay_logical`。普通文件、目录、缺值和离线清单分开断言 |
| 改排名、排序或退格 | `relevance.rs` 中 `compact_literal_ranking_keeps_unicode_and_whole_word_scores`，`sort_index.rs` 中 `small_filtered_sorts_match_full_orders_without_building_them`，桥接层的 `backspacing_restores_only_compatible_current_prefixes`、`relevance_uses_the_current_query_and_preserves_the_matched_set`。另有 `bridge/src/sort.rs` 的测试专用完整路径比较器 |
| 改异步交付 | 桥接层的 `bridge_owns_buffers_pages_results_and_rejects_stale_work`、`selection_remap_tracks_ids_but_rejects_reused_nodes`，以及 [live_profile.py](../../Tests/live_profile.py)。分别安排晚到的页、取消的查询和删除后重用的槽位 |

在 macOS 仓库根目录且已有对应工具链时，按需选下面的命令。先运行一条能区分错误和正确行为的用例。检查测试输出中实际运行的条数，名称过滤器拼错时也可能得到成功退出码。

```sh
source scripts/env.sh
cargo test --locked -p everything-mac-syntax --test precedence_matrix
cargo test --locked -p query-segmentation test_query_segmentation
cargo test --locked -p search-cache --lib scoped_results_preserve_global_order_and_semantics
cargo test --locked -p search-cache --test metadata_filters_tests
cargo test --locked -p everything-native --lib backspacing_restores_only_compatible_current_prefixes
cargo test --locked -p everything-native --lib bridge_owns_buffers_pages_results_and_rejects_stale_work
```

如需验证一个新快路径，保留能强制走原路径的测试入口。输入应覆盖阈值两侧、空输入、空范围、同名跨目录、大小写与 Unicode、通配符、清单的虚拟祖先和缺值，以及同一实例内的创建、改名、删除与退格。将以下步骤放进同一测试夹具。

```text
对每份数据、每种匹配设置和每一次编辑
    reference = 同一版本数据上强制完整求值并应用相同排序
    candidate = 正常入口，允许选择快路径和复用
    比较成功、报错、取消三类结局
    若成功，比较总数、高亮、完整有序路径和每列可选值
    用不同页长重新拼接结果，与整份有序输出逐项比较
    若已建立新代次，再请求旧页，断言被拒绝
```

不能只比较两个结果集合的交集大小，也不能取各自前十条再排序比较。相同进程、相同索引实例可直接对照 ID。跨版本若槽位分配发生变化，先保留差异证据，再单独比较路径、可选字段和合法平局规则，确认集合和次序分别受到什么影响。

### 第十九步，证明性能来自哪段工作

[benchmark_prefix.py](../../Tests/benchmark_prefix.py) 接收两份已构建的动态库。将下面的两个参数替换为自己的基线与候选路径。默认数据包含 160,000 个生成文件和额外的边界记录，`--dense` 让生成文件共享 `IMG-` 前缀，用来观察密集路径的回退。

```sh
python3 Tests/benchmark_prefix.py "$baseline_library" "$candidate_library" --samples 40
python3 Tests/benchmark_prefix.py "$baseline_library" "$candidate_library" --samples 40 --dense
```

脚本将 Rayon 线程数设为四，用不同进程分别载入两份库。先比较总数和按每页 256 条串联的行 JSON 摘要，对失败回复也有比较。摘要包含行 ID，且没有单独覆盖高亮词。之后交错执行固定种子打乱的查询，丢弃前四轮，统计中位数与 p95。它取的是 `search_ms`。这项数值不包含窗口排队、布局和绘制。

若瓶颈是排序，另看 `search_and_sort_ms`。空查询直接取静态顺序时 `search_ms` 可以为零，仍然有建立顺序、复制和翻转 ID 的代价。若瓶颈是键入反馈，跟到实际首屏绘制。若瓶颈是内存，同时记录峰值 RSS、常驻排序数组、同名倒排展开、并行分块临时向量和位图最高槽位。若瓶颈是文件读取，报告检查了多少候选、实际打开了多少文件和读取字节数。更多测量口径见 [验收记录](../VALIDATION.md)。

交接时写清四件事。哪一条用户操作发生变化，哪个条件选择了新分支，哪些对照说明有序结果和缺值仍正确，以及哪些数据规模、系统版本或真实窗口尚未验证。把实测值、理论上界和待验证的假设分开，下一位开发者才能依据同一组输入继续改进。
