# 字体、排版与图标

## Smartisan T 黑

字体来自用户提供的 Smartisan+T+黑.zip。包内共有 Thin、Light、Regular、Medium、Bold、Heavy 六个静态字重。本机定制版使用原始 TTF 中的三款。扩展名为 TTF，字体文件内的签名为 OpenType/CFF，因此网页按 OpenType 提供。Core Text 读取到的字体家族为 **Smartisan Compact CNS**，通过真实 PostScript 名称选择各个字重。

| 使用位置 | 字号 | 字重 | 布局 |
| --- | --- | --- | --- |
| 工作区标题 | 28 pt | Bold 700 | 单行，原生字距 |
| 品牌名称 / 弹窗标题 | 22 / 21 pt | Bold 700 | 与图标、表单保持独立间距 |
| 搜索输入 | 17 pt | Regular 400 | 原生 NSTextField、独立图标和清除区域 |
| 文件名、正文、侧栏 | 14 pt | Regular 400 | 多行正文目标行高 20 pt，默认结果行高 32 pt |
| 激活的导航、一般强调 | 14–16 pt | Medium 500 | 使用真实 Medium 字重 |
| 路径、大小与日期 | 13 pt | Regular 400 | 数字列靠右，窄窗口可使用紧凑行距 |
| 分组名、表头和状态 | 12 pt | Regular 400 或 Medium 500 | 单行；窗口的剩余空间优先给名称和路径 |

Apple 中国 Mac 网页的正文样式采用 17 px，中文正文和导航的字距设为零。Microsoft Fluent 2 的网页层级中，正文为 14/20 px，说明文字为 12/16 px。Everything 采用这些层级关系，并按桌面原生控件的点数重新设置。中文正文、文件名和按钮保留字体本身的字面宽度。搜索框选用稍大的字号，次级信息通过字重和系统语义文字颜色区分。[Apple 中国 Mac 页面](https://www.apple.com.cn/mac/) · [Apple 中文页面样式](https://www.apple.com.cn/_apps/artisan/_next/static/css/87eb2e0274dae197.css) · [Microsoft Fluent 2 网页排版](https://fluent2.microsoft.design/typography/)

本机定制版将三款字体保存到 Contents/Resources/Fonts，注册作用域为当前进程。公开版使用字体册中已安装的字体，缺少相应字重时使用系统字体。SwiftUI 与 AppKit 共用 Typography.swift。系统菜单、访达对话框、系统快速查看和 SF Symbols 由 macOS 绘制。系统图标与缺字由系统完成回退。启用 HTTP 搜索时，网页从同一应用包读取三款字重和原图标的 64 像素表示。手动核对真实文件名、混排英文、浅深两套配色和详情面板窄列。窗口检查还验证三款字体的 PostScript 名称及读到的搜索框和结果行字体。

## 原版橙色准星

启动台、Dock、访达和关于窗口使用 `Resources/AppIcon.icns`。原有橙色准星居中绘制在 1024 px 画布的 824 px 圆角主体内，四周各留 100 px 透明空间。系统负责应用图标的外部材质。侧栏的 32 pt 图标位与 HTTP 页面共用同源的 `Resources/Brand-64.png`，透明边缘直接融合到窗口材质。 [Apple 的 macOS 图标说明](https://developer.apple.com/videos/play/wwdc2025/220/?time=140)

更新图标时运行绘制脚本，用 `iconutil` 生成 ICNS，再重压缩两份资源的 PNG 数据。各尺寸、像素、透明度与色彩配置保持一致。同步更新 `Tests/release_contract.py` 中两个资源的 SHA-256。

```sh
work=$(mktemp -d -t everything-icons)
swift scripts/draw-icon.swift "$work/Everything.iconset"
iconutil -c icns -o "$work/Everything.icns" "$work/Everything.iconset"
python3 scripts/compact-icon.py "$work/Everything.icns" Resources/AppIcon.icns
python3 scripts/compact-icon.py "$work/Everything.iconset/icon_32x32@2x.png" Resources/Brand-64.png
```

## 素材记录

- Regular 的 PostScript 名称为 `SmartisanCompactCNS-Regular`，SHA-256 为 `c6fc17e7970f8f179520c2a42c15331ebf5f28aa4bf7a4d5220aa975d7fca77b`。
- Medium 的 PostScript 名称为 `SmartisanCompactCNS-Medium`，SHA-256 为 `3b9957124e67a16976a6ffbb3217244caa983e6f9d1e24a9418e1642928bf587`。
- Bold 的 PostScript 名称为 `SmartisanCompactCNS-Bold`，SHA-256 为 `5d8945ae80612bf6e72c52b919bd1bee273334b80f43c8409dbb0217f20418f9`。

字体包中未附单独的应用再分发许可凭据。字体内置授权说明指向方正字库，项目 MIT 声明只覆盖适用的源代码。公开分发前应核对字体权利人的授权范围。[字体内置授权说明所指页面](http://www.foundertype.com/index.php/About/bookAuth/key/my_grfs.html)
