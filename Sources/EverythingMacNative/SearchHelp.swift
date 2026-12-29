import AppKit
import SwiftUI

struct SearchHelpEntry: Identifiable {
  let title: String
  let detail: String
  let example: String?
  var id: String { title }
  init(_ title: String, _ detail: String, _ example: String? = nil) {
    self.title = title
    self.detail = detail
    self.example = example
  }
}

enum SearchHelp {
  static let entries: [SearchHelpEntry] = [
    .init("按名称查找", "输入名称中的任意一段。用空格连接多个条件，用双引号保留词组中的空格。", "\"annual report\""),
    .init("组合条件", "竖线表示或，感叹号表示排除，括号用于组合条件。", "(报告 | report) !草稿"),
    .init("通配符", "星号匹配任意多个字符，问号匹配单个字符。", "report*.txt"),
    .init("正则表达式", "使用 Rust 正则语法。筛选菜单中的正则开关也可以对整栏输入生效。", "regex:^IMG_[0-9]+"),
    .init("文件和文件夹", "file: 限定文件，folder: 限定目录。", "folder: 开发"),
    .init("后缀与类别", "可用分号组合扩展名，也可用 audio:、video:、pic:、doc:、exe: 或 zip:。", "ext:pdf;pages"),
    .init("大小", "比较文件的逻辑字节数，支持 KB、MB、GB 和范围。", "size:>10MB"),
    .init("修改、创建和访问日期", "dm:、dc: 和 da: 可接绝对日期或相对时段。访问时间需要本机文件。", "dm:pastweek"),
    .init("目录范围", "infolder: 含后代，parent: 仅查直接子项。路径有空格时用双引号括起。", "infolder:\"~/Documents\""),
    .init("完整路径", "path: 查找路径片段，regexpath: 对整条路径进行正则匹配。", "path:Downloads"),
    .init("名称边界", "支持 wholeword:、startwith:、endwith: 和 wholefilename:。", "startwith:IMG"),
    .init("重复文件", "dupe: 按名称分组，sizedupe: 按大小分组。按 SHA-256 匹配会读取同大小文件的内容。", "file: dupe:sha256"),
    .init("文件内容", "从普通本机文件按块读取文字。先限定目录和扩展名可减少需要读取的文件。另有 utf8content:、utf16lecontent: 和 utf16becontent:。", "ext:md;txt content:会议"),
    .init("目录结构", "child:、childfile: 和 childfolder: 查找含匹配子项的目录；childcount:、childfilecount: 和 childfoldercount: 可比较数量。", "folder: childfile:README.md"),
    .init("元数据", "这些字段使用 macOS 已提取的属性。可用字段取决于该文件的元数据导入器。", "ext:pdf pages:>10"),
    .init("图像与音乐", "可搜索 width:、height:、title:、artist:、album: 和 Finder 标签。", "width:>2000"),
    .init("书签和搜索宏", "在「搜索记录和书签」中保存当前条件，可填写宏名称。保存为 work 后，在搜索中输入 work: 即可调用。"),
    .init("排除与隐藏", "设置中的排除规则决定哪些文件进入索引。右键隐藏的结果可在资料库的「隐藏结果」中恢复。")
  ]
  static func shortcuts(_ activation: String) -> [SearchHelpEntry] {
    [
      .init("全局唤起 · \(activation)", "显示或隐藏搜索窗口。在设置的「通用」页更改快捷键。"),
      .init("⌥⌘F · 模糊搜索", "按顺序匹配文件名，例如「海记」能找到「海岸笔记」。双引号内的词语仍连续匹配。"),
      .init("⌘F · 回车 · ↓", "聚焦并全选搜索文字、提交搜索或进入结果。在第一项按 ↑ 返回搜索栏。"),
      .init("Esc", "输入时先清空搜索，再按一次隐藏窗口。输入法候选和弹层优先接收按键。"),
      .init("⌃Tab · ⇧⌃Tab", "依次切换到后一个或前一个搜索标签页。"),
      .init("⌥↑ · ⌥↓", "在最近的搜索之间切换。"),
      .init("⌘O · ⌘R · 空格", "打开所选文件、在访达中显示，或打开快速查看。"),
      .init("⌘C · ⌥⌘C", "拷贝所选文件或将完整路径拷贝为文本。"),
      .init("F2 · F8 · F9", "重命名、移到废纸篓，或在终端中打开所在文件夹。"),
      .init("⌘A · ⇧方向键 · ⌘点按", "全选、扩展选区或逐项调整选择。"),
      .init("⇧⌘F · ⇧⌘E · ⌘/", "高级搜索、导出当前结果，或打开本窗口。")
    ]
  }
}

@available(macOS 14, *)
struct SearchHelpView: View {
  var prefs: Preferences
  let useExample: (String) -> Void
  var body: some View {
    SyntaxGuide(entries: SearchHelp.entries + SearchHelp.shortcuts(prefs.shortcut?.label ?? "已关闭"),
      useExample: useExample)
  }
}

struct SyntaxGuide: View {
  let entries: [SearchHelpEntry]
  let useExample: (String) -> Void
  @ViewState private var filter = ""
  private var matches: [SearchHelpEntry] {
    if filter.isEmpty { return entries }
    return entries.filter {
      ($0.title + " " + $0.detail + " " + ($0.example ?? "")).localizedCaseInsensitiveContains(filter)
    }
  }
  var body: some View {
    let results = matches
    VStack(alignment: .leading, spacing: 12) {
      let field = TextField("查找语法、快捷键或示例", text: $filter).accessibilityLabel("查找语法、快捷键或示例")
      if #available(macOS 14, *) { field.everythingFieldStyle() }
      else { field.textFieldStyle(.roundedBorder).controlSize(.large) }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          ForEach(results) { entry in
            VStack(alignment: .leading, spacing: 5) {
              Text(entry.title).font(BrandType.heading)
              Text(entry.detail).fixedSize(horizontal: false, vertical: true).textSelection(
                .enabled)
              if let example = entry.example {
                HStack {
                  Text(example).font(BrandType.body).textSelection(.enabled)
                  Spacer()
                  InlineTextAction(title: "拷贝") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(example, forType: .string)
                  }.accessibilityLabel("拷贝「\(entry.title)」示例")
                  InlineTextAction(title: "使用示例") { useExample(example) }
                    .accessibilityLabel("使用「\(entry.title)」示例")
                }
              }
            }
            Divider()
          }
        }.padding(.trailing, 8).padding(.vertical, 4)
      }.overlay {
        if results.isEmpty {
          if #available(macOS 14, *) {
            ContentUnavailableView("没有匹配的语法或快捷键", systemImage: "magnifyingglass")
          } else {
            Label("没有匹配的语法或快捷键", systemImage: "magnifyingglass").foregroundStyle(.secondary)
          }
        }
      }
    }.padding(20).frame(minWidth: 580, minHeight: 430)
  }
}
