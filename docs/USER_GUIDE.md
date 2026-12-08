# Everything 使用手册

## 系统版本

安装包适用于 macOS 12 及以上的 Apple Silicon Mac。macOS 12 和 13 上的 AppKit 窗口提供本机索引、搜索语法、文件夹筛选、相关性排序、EFU、打开与定位。下方的标签页、批量操作和设置面板步骤面向 macOS 14 起的完整工作区。命令行在两种窗口中共用同一个引擎。

## 本地文件和隐私

普通本地文件开箱可搜。音乐、图片、影片、废纸篓和用户资源库在遍历前排除，其中包括邮件、信息、App 容器、iCloud Drive 和系统托管的文件提供商目录。移到其他目录的照片图库和音乐资料库仍按资料包类型排除。普通项目目录中的音频、图片和视频可以搜索。

只需搜索桌面时，在「设置 → 隐私」点「授权桌面…」，并在 macOS 的提示中允许。Everything 会补入获准的目录并重新执行当前搜索。文稿和下载可按同样方式各自授权。macOS 12 和 13 在窗口底部「搜索范围…」中选择目录。应用换签名后，需要重新启用单独授权的目录。

1. 如需把搜索范围扩展到访达可见的本地磁盘，在「隐私」打开完全磁盘访问设置，为「应用程序」中的 Everything 启用访问。列表中缺少它时，用系统设置中的添加按钮选择 `/Applications/Everything.app`。[Apple 的文件访问权限说明](https://support.apple.com/zh-cn/guide/security/secddd1d86a6/web)
2. 退出并重新打开 Everything。默认启用的「自动索引本机个人文件夹与已挂载磁盘」会自动纳入可读的三个本地目录和访达可见的本地磁盘。已有结果在补建期间仍可查找。应用会跳过云端托管、带文件提供商标记或重定向的标准目录。如果访达里显示 iCloud 桌面或文稿，可把需要搜索的文件复制到普通本地目录。[iCloud 桌面和文稿说明](https://support.apple.com/zh-cn/109344)
3. 在「隐私」关闭自动索引开关并重新打开，可回到普通范围。应用会在首个查询前移除失去权限的范围。临时安装包或新签名换版后，可在同一页复查授权状态。
4. 实时更新使用单目录通知，并在后台分批核对其余获准目录。桌面、文稿、下载和显式包含路径优先。深层目录的离线变动会在后台逐步补齐。可以从状态栏重新扫描。

## 搜索与浏览

搜索 `coding` 时，相关性排序和自动排序都会优先显示名称恰好是 `Coding` 的文件夹。点击搜索框旁的文件夹按钮可只看文件夹。状态栏显示「桌面未加入索引」时，从该入口查看原因或授权桌面。

可以直接输入 `desktop/Projects/Design` 这样的连续路径片段。默认搜索忽略大小写。开启「完整单词」或「忽略变音符号」时，路径仍逐层匹配。未加入桌面、文稿或下载时，对应的空结果会显示单独授权入口。

默认全局快捷键为 ⇧⌘空格，可在设置中修改或关闭。⌘F 返回搜索框并全选已提交的文字，↓ 进入结果，空格开启快速查看，⌘O 打开文件，⌘R 在访达中定位。多选支持 ⇧、⌘ 和 ⌘A。⇧⌘F 打开高级搜索，⇧⌘E 导出当前结果，⌘/ 打开带可运行示例的语法帮助。

⌘T 新建搜索标签页，⌘W 关闭当前页，Control-Tab 前进，Shift-Control-Tab 后退。每个标签页单独保存表达式、范围、类别、匹配开关和前进/后退记录，同一窗口共享活动索引。⌘[ 与 ⌘] 可在该页已提交的搜索之间移动。

顶部的「筛选」提供大小写、完整单词、完整路径、正则、忽略变音符号和目录范围。开启后的条件标签可以单独移除。侧栏类别与搜索框条件共同生效。「近期修改」查最近一周。单击列标题对全部命中排序，右键列标题调整可见列、行密度和列宽。大小列显示逻辑大小。右侧的「文件信息」显示选中文件的路径、大小和时间，缩略图取决于系统的快速查看扩展。

应用默认开启「按相关性排序」。文件名包含更多关键词的结果优先，同等覆盖下优先显示连续词组、完整文件名、去掉扩展名后完全匹配的名称和完整单词。开启完整路径搜索时，文件名内的命中优先于只在目录路径内的命中。空搜索、只有属性筛选的搜索和纯正则搜索使用自动排序。在菜单栏「搜索」或工具栏「更多操作」关闭相关性排序可恢复自动排序，点按表头则切换到该列排序。已保存的排序选择在下次打开时生效。

搜索框右侧的 × 会清空并保留输入焦点。输入时 Esc 先清空，再按一次隐藏窗口。拼音候选优先处理这些按键。从别的窗口切回来时，第一次点搜索文字、放大镜或胶囊左侧留白即可开始输入。移到结果表时，已输入的文字会留在原来的高度。窄窗口中的「文件信息」从工具栏弹出，宽窗口在列表右侧展开。没有结果时可点「查看全部文件」。在索引动态中清除筛选只影响动态列表。

| 表达式 | 行为 |
| --- | --- |
| `"annual report" !draft` | 匹配词组，排除草稿 |
| `(预算 \| budget) ext:xlsx;numbers` | 任一关键词和指定扩展名 |
| `pic:`、`video:`、`audio:`、`doc:`、`zip:` | 常见文件类别 |
| `regex:^IMG_[0-9]+` | 文件名正则，遵循 Rust regex 语法 |
| `parent:"~/Downloads"` | 目录的直接子项 |
| `infolder:"~/Documents" ext:pdf` | 目录中的后代 |
| `size:>10MB`、`dm:today`、`dc:pastweek` | 逻辑大小、修改日期、创建日期 |
| `file: dupe:sha256`、`sizedupe:` | 按内容摘要或大小找重复项 |
| `empty:`、`childfilecount:>3`、`childfolder:Sources` | 文件夹内容与直接子项 |
| `len:>50`、`parents:>5`、`noext:` | 名称长度、目录深度、无扩展名 |
| `ext:txt;md content:"会议纪要"` | 顺序读取候选普通文件，查找指定文字 |
| `tag:重要`、`title:手册`、`width:>2000`、`dimensions:1920x1080` | 查询系统可提供的标签、标题或图像属性 |

`content:` 面向原始文字，适用于纯文本和源代码。UTF-8 支持所选大小写规则，UTF-16 LE/BE 以指定字节序的文字匹配。PDF、Office、压缩包等格式中封装的正文需要专门的解析器。macOS 元数据字段依赖本机 Spotlight 导入器和文件提供商，缺失的属性不会匹配。哈希和内容查询会读取磁盘，先给出范围或类型能明显减少 I/O。

在「搜索记录和书签」保存当前条件，书签会保存目录、类别及开关。可选的宏名称由字母开头，如 `work`，在搜索框输入 `work:` 即可展开。宏中的表达式继承当前搜索开关。开启特殊匹配开关的条件可保存为普通书签。历史保留最近 100 个不同的搜索状态。运行记录单独记录从 Everything 打开的路径、次数及最近打开时间。右键「隐藏搜索结果」可暂时从窗口查询中移除文件或整个目录，在「隐藏结果」页恢复。

## 文件操作

F2 对单项重命名，多选时打开批量预览。普通替换按字面处理，正则模式支持 `$1` 捕获组。最多列出前 80 个变化，按钮应用到显示的总项数。已有同名目标会中止操作，并尝试回退本批次已完成的改名。F8 移到系统废纸篓，F9 在设置的终端中打开目录。拷贝到、移到操作遇到冲突时停止并报告，之前完成的项目留在目标目录。可拖拽多选文件到访达。离线清单提供路径拷贝和导出，实际文件操作依赖本机索引。

## 索引和配置

「设置 → 索引」的默认根目录 `/` 覆盖启动盘及获准的本地磁盘。用「恢复默认值」可撤销自定义的索引限制。忽略路径、重新包含路径和排除规则各占一行。排除名称或 glob 作用于包含的目录，例如 `node_modules`、`*.log`、`**/build/**`。外置卷可用 `/Volumes/卷名` 手动指定，网络卷也通过显式路径选择，读取权限由 macOS 决定。启动盘 Data 卷的 Finder 路径和原始挂载路径共用同一目录条目。可用 `infolder:"~/Documents"` 或文稿的绝对路径筛选结果。

无界面运行可用 `EVERYTHING_PROFILE=~/Library/EverythingService wx watch ~/Documents`。再次运行同一配置的 `wx watch` 可续接保存的游标。按 Ctrl-C 或发送 SIGTERM 会保存并退出。已运行 GUI 或另一个写进程时，使用同一配置的 `wx live` 查询。GUI 的「设置 → 通用」可登记登录项，最终状态取决于系统登录项设置。

默认配置目录为 `~/Library/Application Support/local.everything.finder/`。独立配置可通过 `--profile 目录` 或 `EVERYTHING_PROFILE` 指定。每个配置拥有独立的索引、设置、书签和本地套接字。同一配置的常驻窗口使用互斥锁。离线清单和只读诊断有独立生命周期。

## EFU 与命令行

`wx` 位于应用包的 `Contents/MacOS`，与图形界面共用 `Contents/Frameworks` 下的搜索库。可通过完整路径或保留应用包的符号链接运行。以下示例假设 `wx` 已在 PATH 中。

```sh
wx --index ~/Documents/资料.db scan ~/Documents --exclude node_modules
wx --index ~/Documents/资料.db search 'ext:pdf dm:pastweek' --sort modified --descending
wx --index ~/Documents/资料.db search '年度 预算 ext:xlsx' --sort relevance
wx --index ~/Documents/资料.db search '^IMG_[0-9]+' --regex --limit 20 -f json
wx --index ~/Documents/资料.db search 'file:' -f efu > ~/Desktop/文件.efu
wx --index ~/Desktop/文件.efu search 'ext:pdf' --count
wx live 'ext:swift' --limit 10
```

输出格式有 `txt`、`nul`、`csv`、`efu`、`m3u`、`json` 和 `jsonl`。EFU 使用 `Filename,Size,Date Modified,Date Created,Attributes`，日期导出为 Windows FILETIME，读取时也接受已支持的 ISO 格式。CSV 引号、逗号、Unicode 和原始 Windows 路径可往返。相同完整路径在索引中合并。单个窗口一次使用一个本地索引或一份文件清单。

## 本地程序接口

正常运行的 Everything 提供配置目录下权限为 `0600` 的 Unix 套接字 `search.sock`。每个连接发送一行 UTF-8 JSON，以换行结束，接收一行 JSON 后关闭。请求上限 64 KiB，默认一页 100 项，单页上限 4,096 项。原始索引查询与窗口里的个人宏、隐藏结果、选择和排序相互独立。

```json
{"query":"ext:md","folder":"","case":false,"flags":0,"offset":0,"limit":10}
```

成功响应含 `status`、`total`、`offset` 与 `results`。每条记录包含 `filename`、`directory`、`size`、`created`、`modified`、`attributes`。可选值缺失为 null。失败返回 `status: "error"` 和 `error`。匹配位可按位相加，1 匹配路径，2 完整单词，4 整条正则，8 忽略变音符号。时间字段采用与 EFU 相同的 FILETIME。

## HTTP、ETP 和下载

在设置中选择协议并启动共享。默认监听 `127.0.0.1:0`，系统分配端口后界面显示地址。CLI 可用以下命令启动或读取结果。

```sh
wx --index ~/Documents/资料.db serve --protocol http --bind 127.0.0.1:8080
wx --index ~/Documents/资料.db serve --protocol etp --bind 127.0.0.1:2121
wx remote 127.0.0.1:2121 'ext:pdf' --limit 1000 > ~/Desktop/远程清单.efu
curl -G http://127.0.0.1:8080/ --data-urlencode 'search=ext:pdf' -d json=1 -d path_column=1
```

局域网监听需设置密码。命令行从 `EVERYTHING_PASSWORD` 读取，Everything 共享端的用户名为 `everything`。HTTP 使用 Basic，ETP 使用 FTP 登录，两个协议都传输明文，适用于已信任的网络或经保护的隧道。默认仅提供搜索，主动指定 `--share-folder 目录` 才能下载该目录中的常规文件。选定共享目录控制文件下载，搜索结果仍来自所选的整个索引。若需限制可见文件名，应给服务指定单独扫描的索引。服务在查询时检查已保存快照的修改时间；实时内存结果可用 `wx live` 获取。

ETP 客户端使用 `SITE EVERYTHING` 和分页；HTTP 的 `offset`、`count` 控制分页，单页上限为 10,000 项。ETP 的目录浏览和下载支持被动连接。GUI 的「从 ETP 获取清单」按选定上限将服务器返回的结果读成临时 EFU，可以再从文件菜单导出。

## 外观、迁移和文件位置

应用使用系统液态玻璃。降低透明度、增加对比度与减少动态效果跟随 macOS 的辅助功能设置。字体使用当前进程可用的 Smartisan Compact CNS 三款字重，公开版缺少字体时按对应字重使用系统字体。原版橙色准星应用图标同时用于访达、Dock、侧栏和共享页面。

默认索引、偏好和书签位于 ~/Library/Application Support/local.everything.finder。旧实例正常退出后，首次启动会整体迁移旧目录，并保留索引事件游标。两个目录已经存在时优先使用当前目录。自定义配置目录继续使用自己的快照。菜单的「帮助」可打开随包手册。公开源码与发行步骤见 CONTRIBUTING.md。
