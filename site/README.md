# Everything 宣传站

[中文官网](https://everything.traesite.cn/) · [English](https://everything.traesite.cn/en.html) · [构建与分发手册](../docs/handbook/DISTRIBUTION.md) · [维护者发行流程](../CONTRIBUTING.md)

这是通过 TRAE CN「一键部署」发布的独立产品站，原项目名为 Everything for Mac。GitHub Pages 使用另一份[界面导览](../docs/index.html)，从公开 `main` 的 `/docs` 发布。更新版本时两处都要检查。

所有命令均从**仓库根目录**执行。修改 [中文页](public/index.html)、[英文页](public/en.html) 和 [静态资源](public/assets/) 后，用 [prepare-site.py](../scripts/prepare-site.py) 生成单独的部署目录。**只把脚本输出的目录交给托管平台。**

## 内容与媒体

- 首屏展示实际 macOS 窗口。深浅色图取自项目已有的合成文件夹具，提供 800 和 1,520 像素两档 WebP。大图链接便于手机放大查看。
- 页首、下载区与浏览器标签页使用同一份 128 像素白瓷底应用图标。实窗中的角色使用透明底。
- 搜索面板只筛选随 HTML 提供的五条示例。输入 `path:Pictures/ ext:heic` 应只剩 `Pictures/Coast/海岸.heic`，点击「海岸」或英文页的「Coast」应得到两项。支持名称、路径（可带 `path:`）、扩展名以及空格组合。完整搜索语法由应用实现，页面链接到仓库里的查询手册。
- 首屏的「首次使用」链接直达 `#setup`。三步说明涵盖安装、可选的完全磁盘访问和首次搜索。中英文页面也应说明六个个人文件夹的授权、普通媒体与应用资料库的差别，以及经典窗口的右键和拖出操作。macOS 27.3 起，指南的设置按钮打开「隐私与安全」，用户再点「完全磁盘访问权限」。旧版系统仍尝试直接打开权限页面。折叠内容列出手动查找的路径。应用内可从「帮助 → 完全磁盘访问指南…」重新查看引导。
- 录屏复用 GitHub 导览的 6.67 秒无声视频。访客点播放后浏览器才请求 MP4。页面使用系统字体，静态资源与 HTML 同站提供。
- 产品页的信息层级参考 [Google Chrome](https://www.google.com/chrome/)、[Apple MacBook Air](https://www.apple.com/macbook-air/) 和 [Linear](https://linear.app/)。实窗素材与界面构图使用 Everything 自己的内容。

## 1　确认文件范围

| 位置 | 作用 | 当前内容 |
| --- | --- | --- |
| `site/public/` | 纳入 Git 的源文件 | 两页 HTML 及九个资源，共 11 项。资源包括应用图标、视频封面、MP4、CSS、JavaScript 和四张不同主题与尺寸的 WebP |
| `build/release/<版本>/` | 已经验证的发行附件 | `Everything-<版本>-arm64.dmg`、`Everything-<版本>-source.tar.gz` 和发行页原始 `SHA256SUMS` |
| `build/site-<版本>/` | 生成的静态部署根 | 11 个源文件加 `downloads/` 下的 DMG 和校验文件，共 13 个文件。源码归档保留在 GitHub |

只修改源文件。脚本用 `PAGES` 和 `ASSETS` 明确列出要复制的文件，不递归复制开发目录。新增展示资源时同步改清单和页面引用。不要提交 `.trae/`、`site/public/downloads/`、安装盘或其他本机文件，也无需把附件拷入源码目录。

## 2　更新双语页面并检查源码

版本取自 [Info.plist](../Resources/Info.plist) 的 `CFBundleShortVersionString`。中英文各有三个直接下载入口，分别位于页首导航、首屏按钮和下载横幅。它们都应指向 `downloads/Everything-<版本>-arm64.dmg`。同步更新可见版本号、静态资源的缓存版本、首次使用说明、`downloads/SHA256SUMS` 与对应的 GitHub 发行页备用链接。

```sh
python3 scripts/prepare-site.py --check
```

此命令不需要安装包。它会检查清单文件、拒绝符号链接，并核对两页的下载地址、发行页及可识别的本地引用。可见文案、外部地址是否可用和实际排版仍需在页面中确认。仅预览源页面时可以从 `site/public/` 启动本地静态服务器，下载功能请在下一步生成的目录中检查。

## 3　组装与预览

使用与源码版本一致的完整发行附件。维护者从发行源码打包时先完成[本地发行验收](../docs/handbook/DISTRIBUTION.md#双历史和发行盘)。已持有验证过的三件套时，直接在其所在目录对照原始清单，再生成部署目录。

```sh
version=$(python3 -c 'import plistlib, pathlib; print(plistlib.loads(pathlib.Path("Resources/Info.plist").read_bytes())["CFBundleShortVersionString"])')
release="build/release/$version"
(cd "$release" && shasum -a 256 -c SHA256SUMS) &&
  python3 scripts/prepare-site.py
```

两个附件均应显示 `OK`。脚本要求清单中恰好有本版本 DMG 与源码的两行摘要。它在临时目录复制页面、安装盘和原始清单，复验复制后的 DMG 及清单内容，通过后才将目录改名并打印输出路径。脚本本身不核对源码归档字节，保留上面的完整校验步骤。

已有同名输出时脚本会拒绝覆盖。只更新文案或重做同一版本时，用新的 `--out` 保留原部署目录以供回退。发行附件位于其他位置时，用 `--release` 指定已验证的目录。例如，以下命令沿用上一步的变量，额外生成一份预览目录。

```sh
python3 scripts/prepare-site.py --release "$release" --out "build/site-$version-preview"
```

预览实际准备发布的目录，若指定了 `--out` 则相应替换下面的路径。

```sh
python3 -m http.server 8080 --bind 127.0.0.1 --directory "build/site-$version"
```

在浏览器打开 [中文预览](http://127.0.0.1:8080/) 和 [英文预览](http://127.0.0.1:8080/en.html)。检查手机及桌面宽度、键盘到达下载入口、浅深切换、试搜和空结果、Esc 清空、首次使用折叠说明、FAQ 与视频播放。完成后按 Control-C 停止服务器。

## 4　部署并校验真实下载

在获得发布授权后，从 TRAE CN 原部署对话用「一键部署」更新 Everything for Mac。选择直接包含 `index.html`、`en.html`、`assets/` 和 `downloads/` 的生成目录。不要选择整个仓库、`build/` 或含宿主状态的目录。[TRAE 产物部署](https://docs.trae.cn/ide_deploy-artifacts)

匿名访问正式站的两种语言，确认版本一致、三处按钮都指向本站、备用链接能打开对应 Release。把站点下载的 DMG 和 `SHA256SUMS` 放到独立目录，将下例的 `downloaded` 改成该目录，沿用第 3 步的 `version` 和 `release`。

```sh
downloaded="build/site-download-$version"
name="Everything-$version-arm64.dmg"
cmp "$release/SHA256SUMS" "$downloaded/SHA256SUMS" &&
  (cd "$downloaded" && awk -v file="$name" '$2 == file' SHA256SUMS | shasum -a 256 -c -)
```

预期 `cmp` 没有输出，随后安装盘显示 `OK`。这表示下载的清单与本机发行清单一致，安装盘摘要符合对应行。镜像目录只有安装盘，直接对其执行完整的 `shasum -c` 会因缺少源码包而报错。若下载内容意外变成 HTML、文件不完整或摘要不同，保留下载样本，检查部署根与版本，必要时重新部署上一份已验证目录。
