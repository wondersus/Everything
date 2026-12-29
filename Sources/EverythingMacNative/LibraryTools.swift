import AppKit
import SwiftUI

struct RunRecord: Identifiable, Codable {
  var path: String
  var uses: Int
  var last: Date
  var id: String { path }
}

@available(macOS 14, *)
extension SearchLibrary {
  /// Expand a complete macro token outside quotes. A visited set catches bookmark cycles.
  func expandedQuery(_ source: String) throws -> String {
    let aliases = Dictionary(
      saved.compactMap { item in item.alias.map { ($0.lowercased(), item.state) } },
      uniquingKeysWith: { a, _ in a })
    guard !aliases.isEmpty, source.contains(":") else { return source }
    let separators: Set<Character> = ["!", "|", "(", ")", "<", ">"]
    func expand(_ phrase: String, seen: Set<String>) throws -> String {
      guard seen.count < 16 else { throw messageError("搜索宏嵌套超过 16 层") }
      var quoted = false
      var escaped = false
      var token = ""
      var result = ""
      func flush() throws {
        defer { token = "" }
        let key = String(token.dropLast()).lowercased()
        guard token.last == ":", let state = aliases[key] else {
          result += token
          return
        }
        guard !seen.contains(key) else { throw messageError("搜索宏循环引用了「\(key)」") }
        let value = try expand(state.query, seen: seen.union([key]))
        var pieces = [value.isEmpty ? "" : "(" + value + ")"]
        if let id = state.collectionID, let c = FileCollection(rawValue: id) {
          pieces.append(c.query)
        }
        if !state.directory.isEmpty { pieces.append("infolder:" + state.directory) }
        let joined = pieces.filter { !$0.isEmpty }.joined(separator: " ")
        result += joined.isEmpty ? "*" : "(" + joined + ")"
      }
      for c in phrase {
        if !quoted && (c.isWhitespace || separators.contains(c)) {
          try flush()
          result.append(c)
          escaped = false
          continue
        }
        token.append(c)
        if c == "\"" && !escaped { quoted.toggle() }
        if c == "\\" { escaped.toggle() } else { escaped = false }
      }
      try flush()
      return result
    }
    return try expand(source, seen: [])
  }
}

@available(macOS 14, *)
struct LibraryActivityView: View {
  let model: Model
  let pane: Int
  var body: some View {
    VStack(alignment: .leading) {
      if pane == 1 {
        HStack {
          Text("已打开的文件").font(BrandType.heading)
          Spacer()
          Button("清空记录", role: .destructive) { model.library.clearRuns() }
            .everythingButtonStyle().disabled(model.library.runs.isEmpty)
        }
        if model.library.runs.isEmpty {
          ContentUnavailableView("暂无运行记录", systemImage: "clock")
        } else {
          List(model.library.runs) { row in
            Button {
              model.actions.perform("open", paths: [row.path])
            } label: {
              HStack {
                VStack(alignment: .leading) {
                  Text((row.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                  Text(row.path).font(BrandType.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer()
                Text("\(row.uses) 次").font(BrandType.caption.monospacedDigit()).foregroundStyle(
                  .secondary).fixedSize()
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(row.last.formatted())
              .accessibilityHint("打开这个文件")
          }.scrollContentBackground(.hidden)
        }
      } else {
        HStack {
          Text("已隐藏的结果").font(BrandType.heading)
          Spacer()
          Button("全部恢复") {
            model.library.unomit(nil)
            model.submit()
          }.everythingButtonStyle().disabled(model.library.omitted.isEmpty)
        }
        if model.library.omitted.isEmpty {
          ContentUnavailableView("没有隐藏结果", systemImage: "eye")
        } else {
          List(model.library.omitted, id: \.self) { path in
            HStack {
              Text(path).lineLimit(2).truncationMode(.middle).help(path)
              Spacer()
              InlineTextAction(title: "恢复") {
                model.library.unomit(path)
                model.submit()
              }.accessibilityLabel("恢复「\(path)」")
                .accessibilityHint("在搜索结果中重新显示此项")
            }
          }.scrollContentBackground(.hidden)
        }
      }
    }
  }
}
