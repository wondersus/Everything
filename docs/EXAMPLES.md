# 查询范例

以下表达式可直接粘贴到 Everything 搜索框。目录和文件名是示例，可改成你自己的项目名称。索引范围、语言与匹配开关会影响命中。

## 先缩小位置

| 场景 | 查询 |
| --- | --- |
| 找到一个完整名称为 Coding 的文件夹 | `folder: exact:Coding` |
| 找到桌面 Projects 下的 Design | `desktop/Projects/Design` |
| 只看下载目录里的直属 PDF | `parent:"~/Downloads" ext:pdf` |
| 查项目目录和它的子目录中的 Markdown | `infolder:"~/Documents/Projects" ext:md` |
| 「影片」里的录屏或剪辑 | `infolder:"~/Movies" ext:mov;mp4` |
| 「音乐」里普通子目录中的录音 | `infolder:"~/Music" ext:wav;aif;m4a` |
| 「图片」里的相片原件 | `infolder:"~/Pictures" ext:heic;dng` |
| 只看名字包含 Assets 的目录 | `folder: Assets` |

`parent:` 匹配直接子项，`infolder:` 包括子目录。若桌面、文稿、下载、影片、音乐或图片尚未加入索引，可在「设置 → 隐私」或经典窗口底部的「搜索范围…」逐一授权。以上媒体查询只查普通本地文件，应用管理的资料库仍会跳过。[目录范围](USER_GUIDE.md#本地文件和隐私)

## 把时间、类型和名称组合起来

| 场景 | 查询 |
| --- | --- |
| 查看本周修改的设计说明 | `design ext:md;pdf dm:pastweek` |
| 找出比 10 MB 大的 PNG 或 JPEG | `ext:png;jpg;jpeg size:>10MB` |
| 搜索「预算」或「budget」的电子表格 | `(预算 \| budget) ext:xlsx;numbers` |
| 匹配引号里的固定词组，排除草稿 | `"annual report" !draft` |
| 查相机生成的照片名 | `regex:^IMG_[0-9]+ ext:heic;jpg` |
| 查含有 Sources 子目录的文件夹 | `folder: childfolder:Sources` |

可在「高级搜索」中填写时间、扩展名、大小、目录和关键词。要重复使用同一个条件组合，可在「搜索记录和书签」保存整个搜索状态。

## 正文、重复项和清单

```text
infolder:"~/Documents/Projects" ext:txt;md content:"会议纪要"
ext:mov;mp4 file: dupe:sha256
```

第一条在项目目录中读取文本内容。第二条在候选视频中查相同的内容摘要。先选定目录与类型可以减少实际文件读取。文本查询支持 UTF-8 和 UTF-16，格式支持范围见[正文搜索说明](USER_GUIDE.md#搜索与浏览)。

在另一台设备上导出 Windows Everything EFU 时，保留包含文件名的标准列。用 Everything 的「打开索引或 EFU 清单…」载入，照常按名称、类型、时间或大小筛选，再导出所需结果。Windows 路径按清单中的拼写显示。

## 在终端里重复同一套搜索

```sh
wx="/Applications/Everything.app/Contents/MacOS/wx"

# 查询正在运行的图形界面使用的实时索引
"$wx" live 'folder: exact:Coding' --limit 10

# 用 EFU 检查离线目录
"$wx" --index "$HOME/Downloads/catalog.efu" search 'ext:pdf' --count

# 查询已保存的索引并输出指定格式
"$wx" --index "$HOME/Library/Application Support/local.everything.finder/everything-mac.db" \
  search 'file: ext:pdf dm:pastweek' --sort modified --descending --limit 20 -f json
```

`wx live` 查询当前用户的运行实例。`wx search` 读取指定快照或清单。导出格式、独立配置和 HTTP / ETP 接口见[完整手册](USER_GUIDE.md)。
