import AppKit
import Darwin
import SwiftUI

struct RenameItem: Identifiable {
  let source: URL
  let destination: URL
  var id: String { source.path }
}

enum FileBatch {
  static func renameExclusive(path: String, name: String) throws -> String {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
      throw messageError("请输入有效文件名。")
    }
    let destination = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(
      name
    ).path
    if path == destination { return destination }
    let result = path.withCString { from in
      destination.withCString { to in renamex_np(from, to, UInt32(RENAME_EXCL)) }
    }
    if result != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    return destination
  }
  static func plan(_ paths: [String], find: String, replacement: String, regex: Bool) throws
    -> [RenameItem]
  {
    guard !find.isEmpty else { return [] }
    let pattern = regex ? find : NSRegularExpression.escapedPattern(for: find)
    let expression = try NSRegularExpression(pattern: pattern)
    let template = regex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
    var destinations = Set<String>()
    let parents = Set(paths)
    return try paths.compactMap { path in
      let url = fileURL(path)
      let old = url.lastPathComponent
      let name = expression.stringByReplacingMatches(
        in: old, range: NSRange(old.startIndex..., in: old), withTemplate: template)
      guard name != old else { return nil }
      guard !name.isEmpty, ![".", ".."].contains(name), !name.contains("/"), !name.contains("\0")
      else {
        throw messageError("文件名「\(name)」无效")
      }
      var parent = url.deletingLastPathComponent()
      while parent.path != "/" && !parent.path.isEmpty {
        if parents.contains(parent.path) { throw messageError("请分别重命名文件夹和其中的项目") }
        parent.deleteLastPathComponent()
      }
      let destination = url.deletingLastPathComponent().appendingPathComponent(name)
      guard destinations.insert(destination.path).inserted else {
        throw messageError("多个项目会改为「\(name)」")
      }
      return RenameItem(source: url, destination: destination)
    }
  }

  static func apply(_ plan: [RenameItem]) throws {
    var completed: [RenameItem] = []
    for item in plan {
      do {
        _ = try renameExclusive(
          path: item.source.path, name: item.destination.lastPathComponent)
        completed.append(item)
      } catch {
        var failed: [String] = []
        for earlier in completed.reversed() {
          do {
            _ = try renameExclusive(
              path: earlier.destination.path, name: earlier.source.lastPathComponent)
          } catch { failed.append(earlier.destination.path) }
        }
        let detail = failed.isEmpty ? "" : "\n以下项目需要手动还原：\n" + failed.joined(separator: "\n")
        throw messageError(
          "「\(item.source.lastPathComponent)」重命名失败。\(error.localizedDescription)\(detail)")
      }
    }
  }

  static func transfer(_ paths: [String], to directory: URL, move: Bool) throws {
    let manager = FileManager.default
    let folder = directory.resolvingSymlinksInPath().standardizedFileURL.path
    for path in paths {
      let source = fileURL(path)
      let actual = source.resolvingSymlinksInPath().standardizedFileURL.path
      if folder == actual || folder.hasPrefix(actual + "/") {
        throw messageError("目标文件夹位于所选项目中。请选择其他位置。")
      }
    }
    for path in paths {
      let source = fileURL(path)
      let target = directory.appendingPathComponent(source.lastPathComponent)
      do {
        if move {
          try manager.moveItem(at: source, to: target)
        } else {
          try manager.copyItem(at: source, to: target)
        }
      } catch {
        throw messageError(
          "处理「\(source.lastPathComponent)」时停止。已完成的文件可在「\(directory.lastPathComponent)」中找到。\(error.localizedDescription)"
        )
      }
    }
  }
}

@available(macOS 14, *)
struct BatchRenameView: View {
  let model: Model
  @ViewState private var find = ""
  @ViewState private var replacement = ""
  @ViewState private var regex = false
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let result = Result {
      try FileBatch.plan(model.batchPaths, find: find, replacement: replacement, regex: regex)
    }
    let plan = (try? result.get()) ?? []
    VStack(alignment: .leading, spacing: 16) {
      Text("批量重命名").font(BrandType.panel)
      Grid(alignment: .leading) {
        GridRow {
          Text("查找")
          TextField("原文件名中的文字", text: $find)
        }
        GridRow {
          Text("替换为")
          TextField("新的文字", text: $replacement)
        }
      }.textFieldStyle(.roundedBorder)
      Toggle("使用正则表达式", isOn: $regex).toggleStyle(.switch)
      if case .failure(let error) = result {
        Text(error.localizedDescription).foregroundStyle(.red)
      }
      Text("预览 · \(plan.count) 项").font(BrandType.heading)
      List(plan.prefix(80)) { item in
        HStack {
          Text(item.source.lastPathComponent).foregroundStyle(.secondary)
          Image(systemName: "arrow.right").font(BrandType.caption).accessibilityHidden(true)
          Text(item.destination.lastPathComponent)
        }
      }
      HStack {
        Spacer()
        Button("取消") { dismiss() }.everythingButtonStyle().keyboardShortcut(.cancelAction)
        Button("应用重命名") {
          dismiss()
          model.actions.run { try FileBatch.apply(plan) }
        }.everythingButtonStyle(prominent: true).keyboardShortcut(.defaultAction)
          .disabled(plan.isEmpty)
      }
    }.padding(24).frame(minWidth: 530, minHeight: 430)
  }
}

@available(macOS 14, *)
extension FileActions {
  func chooseTransfer(_ paths: [String], move: Bool) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = move ? "移到这里" : "拷贝到这里"
    panel.message = "选择 \(paths.count) 个项目的目标文件夹"
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    run { try FileBatch.transfer(paths, to: folder, move: move) }
  }
  func chooseApplication(_ paths: [String]) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(filePath: "/Applications")
    panel.prompt = "用此应用打开"
    guard panel.runModal() == .OK, let app = panel.url else { return }
    NSWorkspace.shared.open(paths.map(fileURL), withApplicationAt: app, configuration: .init()) {
      [weak self] _, error in
      DispatchQueue.main.async { if let error { self?.model?.error = error.localizedDescription } }
    }
  }
}
