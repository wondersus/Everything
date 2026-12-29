import AppKit
import QuickLookThumbnailing
import SwiftUI

@available(macOS 14, *)
struct MatchOptions: View {
  @Bindable var model: Model
  private func flag(_ bit: UInt8) -> Binding<Bool> {
    Binding(
      get: { model.matchFlags & bit != 0 },
      set: { model.setMatchFlag(bit, enabled: $0) })
  }
  private func option(_ label: String, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
      Text(label).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("匹配选项").font(BrandType.heading)
        Spacer()
        Button("重置") {
          model.sensitive = false
          model.matchFlags = 0
          model.directory = ""
        }.everythingButtonStyle().accessibilityLabel("重置匹配选项")
          .disabled(!model.hasCriteria && !model.fuzzySearch)
      }
      VStack(alignment: .leading, spacing: 4) {
        Toggle(isOn: $model.fuzzySearch) {
          HStack(spacing: 8) {
            Text("模糊搜索").font(BrandType.strong)
            Text("⌥⌘F").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityLabel("模糊搜索").accessibilityIdentifier("fuzzy-search")
          .accessibilityHint("按顺序匹配文件名中的字符，快捷键 Option Command F")
        Text("按顺序跳字，搜「海记」可找到「海岸笔记」。")
          .font(BrandType.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      option("区分大小写", isOn: $model.sensitive)
      option("忽略变音符号", isOn: flag(8))
      Divider()
      option("匹配完整单词", isOn: flag(2))
      option("匹配完整路径", isOn: flag(1))
      option("正则表达式", isOn: flag(4))
      Text("开启以上三项中的任一项会关闭模糊搜索。")
        .font(BrandType.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Divider()
      Text("文件夹范围").font(BrandType.strong)
      HStack {
        TextField("文件夹名称或路径", text: $model.directory)
          .everythingFieldStyle().accessibilityLabel("文件夹范围")
          .help(model.directory.isEmpty ? "文件夹名称或路径" : model.directory)
        Button {
          model.chooseDirectory()
        } label: {
          Image(systemName: "folder").frame(width: 18, height: 18)
        }
        .everythingButtonStyle(shape: .circle)
        .accessibilityLabel("选取搜索文件夹").help("选取搜索文件夹")
      }
    }.toggleStyle(.switch).controlSize(.small).padding(18).frame(width: 298)
  }
}

@available(macOS 14, *)
extension Model {
  func chooseDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = "限定范围"
    if panel.runModal() == .OK, let url = panel.url {
      directory = Self.quoted(url.path)
    }
  }
  static func quoted(_ s: String) -> String {
    "\""
      + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      + "\""
  }
}

@available(macOS 14, *)
struct AdvancedSearch: View {
  var model: Model
  @Environment(\.dismiss) private var dismiss
  @ViewState private var words = ""
  @ViewState private var phrase = ""
  @ViewState private var any = ""
  @ViewState private var exclude = ""
  @ViewState private var ext = ""
  @ViewState private var size = ""
  @ViewState private var date = ""
  @ViewState private var contents = ""
  @ViewState private var inFolder = ""
  @ViewState private var duplicate = ""
  private func tokens(_ text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map { Model.quoted(String($0)) }
  }
  private var expression: String {
    var result = tokens(words)
    if !phrase.isEmpty { result.append(Model.quoted(phrase)) }
    if !any.isEmpty { result.append("(" + tokens(any).joined(separator: " | ") + ")") }
    result += tokens(exclude).map { "!" + $0 }
    if !ext.isEmpty {
      result.append(
        "ext:" + ext.split { $0 == "," || $0 == ";" || $0.isWhitespace }.joined(separator: ";"))
    }
    if !size.isEmpty { result.append("size:" + size) }
    if !date.isEmpty { result.append("dm:" + date) }
    if !inFolder.isEmpty { result.append("infolder:" + Model.quoted(inFolder)) }
    if !contents.isEmpty { result.append("content:" + Model.quoted(contents)) }
    if !duplicate.isEmpty { result.append("dupe:" + duplicate) }
    return result.joined(separator: " ")
  }
  var body: some View {
    let query = expression
    VStack(alignment: .leading, spacing: 14) {
      Label("高级搜索", systemImage: "slider.horizontal.3").font(BrandType.panel)
      ScrollView {
        ControlGlassGroup {
          Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
            field("全部词语", "词语之间用空格分隔", $words)
            field("精确短语", "例如 年度报告", $phrase)
            field("任一词语", "例如 合同 报价", $any)
            field("排除词语", "例如 草稿", $exclude)
            field("扩展名", "pdf;pages;docx", $ext)
            field("文件大小", "例如 1MB..20MB", $size)
            field("修改日期", "例如 today、pastweek 或 2026-11-01", $date)
            field("文件内容", "在文件内查找这段文字", $contents)
            GridRow {
              Text("所在文件夹")
              HStack {
                TextField("所有索引位置", text: $inFolder)
                  .everythingFieldStyle().accessibilityLabel("所在文件夹")
                  .help(inFolder.isEmpty ? "所有索引位置" : inFolder)
                Button {
                  chooseSettingsPath(initial: inFolder) { inFolder = $0 }
                } label: {
                  Image(systemName: "folder").frame(width: 18, height: 18)
                }.everythingButtonStyle(shape: .circle)
                  .accessibilityLabel("选择文件夹").help("选择文件夹")
              }
            }
            GridRow {
              Text("重复项")
              Picker("重复项", selection: $duplicate) {
                Text("全部").tag("")
                Text("相同名称").tag("name")
                Text("相同大小").tag("size")
                Text("相同内容（SHA-256）").tag("size;sha256")
              }.labelsHidden().everythingPickerStyle().accessibilityLabel("重复项")
            }
          }
        }.padding(5).padding(.trailing, 7)
      }.frame(height: min(420, max(172, (NSScreen.main?.visibleFrame.height ?? 800) - 335)))
      Divider()
      Text(query.isEmpty ? "全部文件" : query)
        .font(BrandType.caption).textSelection(.enabled).foregroundStyle(.secondary)
        .lineLimit(2).truncationMode(.middle).help(query)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
      HStack {
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).everythingButtonStyle()
        Button("搜索") {
          model.restoreSearch(
            SearchState(query: expression, directory: "", sensitive: model.sensitive))
          dismiss()
        }.keyboardShortcut(.defaultAction).everythingButtonStyle(prominent: true)
      }
    }.padding(24).frame(width: 500)
  }
  private func field(_ label: String, _ prompt: String, _ binding: Binding<String>) -> some View {
    GridRow {
      Text(label)
      TextField(prompt, text: binding).everythingFieldStyle().accessibilityLabel(label)
    }
  }
}

@available(macOS 14, *)
struct FileInspector: View {
  let model: Model
  private struct Source: Equatable {
    let path: String?
    let scale: CGFloat
  }
  @Environment(\.displayScale) private var displayScale
  @ViewState private var details: (path: String, attributes: [FileAttributeKey: Any], thumbnail: NSImage?)?
  private var path: String? { model.selectionCount == 1 ? model.selectedPaths.first : nil }
  var body: some View {
    let source = Source(path: model.offlineCatalog ? nil : path, scale: displayScale)
    VStack(alignment: .leading, spacing: 14) {
      Text("文件信息").font(BrandType.heading)
      if let path {
        ScrollView {
          VStack(alignment: .leading, spacing: 13) {
            let display = DisplayPath.parts(path, offline: model.offlineCatalog)
            let ext = (display.name as NSString).pathExtension
            let current = details?.path == source.path ? details : nil
            let attributes = current?.attributes ?? [:]
            ZStack {
              RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5))
              if let thumbnail = current?.thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().padding(13)
              } else {
                Image(systemName: "doc").font(.system(size: 40, weight: .light)).foregroundStyle(
                  .secondary)
              }
            }.frame(height: 132).accessibilityHidden(true)
            Text(display.name).font(BrandType.heading).textSelection(.enabled)
              .lineLimit(3).truncationMode(.middle).help(display.name)
            Divider()
            info(
              "位置",
              DisplayPath.readable(display.parent, root: model.root, offline: model.offlineCatalog),
              full: display.parent)
            if let type = attributes[.type] as? FileAttributeType {
              info(
                "类型",
                type == .typeDirectory
                  ? (ext.lowercased() == "app" ? "应用程序" : "文件夹") : (ext.isEmpty ? "文件" : ext.uppercased()))
            }
            if let size = attributes[.size] as? NSNumber {
              info(
                "大小", ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file))
            }
            if let date = attributes[.modificationDate] as? Date { info("修改日期", date.formatted()) }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        if !model.offlineCatalog {
          Button {
            model.actions.perform("preview")
          } label: {
            Label("快速查看", systemImage: "eye")
          }.everythingButtonStyle().help("快速查看选中的文件（空格）")
        }
      } else {
        Spacer()
        VStack(spacing: 10) {
          Image(systemName: model.selectionCount > 1 ? "square.stack.3d.up" : "sidebar.right")
            .font(.system(size: 32, weight: .light))
          Text(model.selectionCount > 1 ? "已选 \(model.selectionCount.formatted()) 项" : "选择文件以查看信息")
            .font(BrandType.body)
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity)
        Spacer()
      }
    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .task(id: source) {
        guard let path = source.path else { details = nil; return }
        let meta = await Task.detached(priority: .utility) {
          try? FileManager.default.attributesOfItem(atPath: path)
        }.value
        guard !Task.isCancelled else { return }
        details = (path, meta ?? [:], nil)
        if (path as NSString).pathExtension.lowercased() == "app" {
          details?.thumbnail = NSImage(systemSymbolName: "app", accessibilityDescription: "应用程序")
          return
        }
        let url = URL(fileURLWithPath: path, isDirectory: meta?[.type] as? FileAttributeType == .typeDirectory)
        let request = QLThumbnailGenerator.Request(
          fileAt: url, size: CGSize(width: 186, height: 106),
          scale: source.scale, representationTypes: .all)
        let result = await withTaskCancellationHandler {
          try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        } onCancel: {
          QLThumbnailGenerator.shared.cancel(request)
        }
        if !Task.isCancelled, details?.path == path { details?.thumbnail = result?.nsImage }
      }
  }
  private func info(_ label: String, _ value: String, full: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(BrandType.caption).foregroundStyle(.secondary)
      Text(value).font(BrandType.body).textSelection(.enabled).lineLimit(4).truncationMode(.middle)
        .help(full ?? value).accessibilityLabel(full ?? value)
    }
  }
}

final class InspectorAnchor: NSView {}
@available(macOS 14, *)
struct InspectorBounds: NSViewRepresentable {
  func makeNSView(context: Context) -> InspectorAnchor { InspectorAnchor() }
  func updateNSView(_ nsView: InspectorAnchor, context: Context) {}
}
