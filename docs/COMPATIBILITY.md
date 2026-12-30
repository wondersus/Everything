# Windows Everything 兼容性清单

核对日期为 2026-12-05。对照基线为官网下载页的 Everything **1.4.1.1032**。同页的 **1.5.0.1424b Beta** 单独列出新增范围。下表的 Mac 端说明已更新至 1.1.7。界面功能以 macOS 14 起的完整工作区为准。macOS 12–13 的经典窗口支持分类侧栏、紧凑标题菜单、匹配选项、外观与结果列设置、全局唤起、右键文件操作、多选拖出、列排序和快速查看，差异见[使用手册](USER_GUIDE.md#系统版本)。整版逐项对等、原版数据库互读、Windows 官方客户端互操作认证仍待完成。[官方版本](https://www.voidtools.com/downloads/) · [1.5 说明](https://www.voidtools.com/everything-1.5/)

| Windows 的功能范围 | Everything 1.1.7 的具体行为 | 边界或验证方法 |
| --- | --- | --- |
| 首次建立索引、常驻、快速启动 | 原生目录枚举，内存名称索引，压缩快照，后台元数据刷新。可配置扫描范围 | 已对 108,561 项合成目录和 52,778 项 SDK 目录建库 |
| NTFS MFT、USN、ReFS 文件号和卷维护 | 使用 macOS 文件系统 API、单目录通知和持久化快照。支持目录创建、移动、改名、删除及重启补录 | macOS 用目录核对补齐离线变化，Windows 使用卷上的文件记录和日志。深层目录更新时间随目录规模变化。[官方索引](https://www.voidtools.com/support/everything/indexes/) |
| 卷和文件夹来源 | 按权限纳入可浏览本地卷以及桌面、文稿、下载、影片、音乐、图片中的普通文件。应用程序可查名称，跳过应用包内部。支持自定义根、包含路径、排除路径及 glob | 启动盘 Data 卷通过 Finder 路径计入一次。系统辅助卷、网络卷和媒体应用资料库走各自的范围规则。显式网络路径受服务器及驱动权限约束。[使用手册](USER_GUIDE.md) |
| 始终运行、多个实例、命令行 | GUI 可隐藏、可开菜单栏图标，独立配置可并行。无界面 `wx watch` 持续维护索引和本地 API，可单独作为用户级后台程序运行 | 同一默认配置只有一个写进程。无 Windows 托管的 SYSTEM 服务及权限提升过程 |
| 模糊文件名 | ⌥⌘F 按顺序跳字匹配名称，支持中文、大小写、忽略变音、类别及范围。完整工作区和经典窗口都支持 | 普通搜索默认开启。模糊模式不做错字补偿或拼音转写，不改显式路径和双引号内的匹配规则 |
| 名称、路径及实时键入 | 默认不区分大小写，支持子串、词组、通配、正则、完整词、完整路径、大小写和变音符号开关 | Rust 正则语法不含 PCRE 回溯引用和环视。含非 UTF-8 字节的 Unix 名称在 JSON/界面存在有损显示 |
| 逻辑表达式、目录范围和类型 | 空格与、竖线或、叹号非、分组、扩展名列表、文件/目录类型、直接子项、后代、高级搜索表单 | 解析和别名详见源码及测试。部分 Windows 修饰符、音近匹配和自定义函数仍有差距。[官方搜索参考](https://www.voidtools.com/support/everything/searching/) |
| 大小、时间、结构和文件属性 | 支持逻辑大小、创建/修改/访问日期、长度、目录深度、子项数、文件 ID、常见 Finder 属性 | POSIX inode 只在相应卷有意义。Windows ADS、安全描述符、8.3 短名、压缩/加密属性等无直接等价实现 |
| 正文搜索 | 普通文件按块读取，支持 UTF-8、UTF-16LE、UTF-16BE。取消后停止后续读取 | 未实现 IFilter、任意旧编码、档案内搜索、PDF/Office 正文抽取、持久化全文倒排索引 |
| 重复项和分组 | `dupe:`、`sizedupe:`、`dmdupe:`、`attribdupe:`、`unique:`、`distinct:`。SHA-256 按大小预筛后读取可能重复的普通文件 | 支持键的实际集合见 query/extended.rs。完整 1.5 重复项表达式及所有摘要待补齐。[官方重复项](https://www.voidtools.com/support/everything/find_duplicates/) |
| 结果浏览和快速排序 | 原生虚拟表、多选、全选、键盘导航、行匹配高亮、列宽、显隐、紧凑行距。按名称、路径、逻辑大小、创建/修改时间对全部结果排序 | 由 AppKit/Quick Look 提供文件图标、信息面板和预览。完整 Windows 属性列、所有视图模式和多键排序仍有差异 |
| 文件命令 | 打开、打开方式、访达定位、终端、拷贝文件/名称/路径、拖拽、拷贝到、移到、废纸篓。单项/批量重命名带预览和重名保护 | 批量重命名使用文字或正则替换。缺少原版的全套重命名模板、通用文件操作撤销历史及 Explorer shell 扩展菜单 |
| 查询收藏、筛选和历史 | 独立搜索标签页、前进/后退、类别筛选、书签恢复完整搜索状态、可选命名宏、最近 100 次不同查询、已打开记录、结果隐藏与恢复 | 个人宏与隐藏表属于 GUI 配置。Windows Filters.csv、Bookmarks.csv、Run History.csv 的整体导入迁移待实现 |
| 文件清单、离线索引和导出 | 读取标准五列 EFU，支持 Windows 驱动器路径、UTF-8 引号/逗号、FILETIME。可查询断开连接的清单。导出 EFU、CSV、JSON/JSONL、TXT、NUL 和 M3U | 活动清单一次一份，同路径合并。缺少多清单并入实时索引、专用清单编辑器及完整自选导出列。[EFU 规格](https://www.voidtools.com/support/everything/file_lists/) |
| HTTP 服务 | 浏览器搜索页、JSON、排序及分页、可选 Basic 认证、显式目录只读下载 | 读取最近快照。单页上限 10,000，支持列见使用手册。缺少原版全部主题、INI 选项和自定义应答模板。[官方 HTTP](https://www.voidtools.com/support/everything/http/) |
| ETP/FTP | ETP 查询与过滤、排序、偏移/条数及常见列。被动 FTP 支持目录遍历、列表和只读下载。CLI 和 GUI 可主动取远程清单 | 以公开源码的多行应答为参照，使用独立 Python FTP 客户端验收。尚未在真实 Windows Everything 客户端/服务器做完整矩阵。FTPS、主动连接及未列命令不在本版覆盖内。[官方 ETP](https://www.voidtools.com/support/everything/etp/) · [公开服务端源码](https://github.com/voidtools/etp_server) |
| 命令行、SDK 与系统集成 | `wx scan/watch/search/live/remote/serve/bench`、当前用户的 Unix socket JSON API、Finder 服务、`everything://search`、EFU 文件关联和全局热键 | Win32 `Everything32/64.dll`、窗口消息 IPC、`es.exe` 命令行二进制和 Windows 注册表协议无法直接装入 macOS 进程。[官方 SDK](https://www.voidtools.com/support/everything/sdk/) |
| 1.5 扩展及生态 | 部分复合重复项、原生媒体属性、宏、隐藏结果和运行记录已实现 | Everything Server 插件协议、通用插件 ABI、全部内容/属性索引、图像/媒体属性运算、自定义列、完整布局会话、多索引联合等仍待开发或独立互操作验证。[官方插件](https://www.voidtools.com/en-us/support/everything/plugins/) |

## 比较时应保留的条件

同一个输入框中的相同拼写，在两边可能代表不同的文件系统属性或正则方言。比较搜索结果时应记录实际文件清单、时区、大小写、变音符号、全词和完整路径开关，以及选择的是 1.4 还是 1.5。引擎测试数量和平均延迟不能推导 Windows 功能覆盖率。最有价值的下一组对照样本是同一份 EFU 在两个真实程序上的结果集合、排序、分页和缺值行为。
