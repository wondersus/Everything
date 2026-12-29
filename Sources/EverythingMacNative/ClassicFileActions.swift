import AppKit
import UniformTypeIdentifiers

/// Receives only paths already resolved from the current Rust selection.
final class ClassicFileActions {
  let preview = PreviewController()
  private let queue = DispatchQueue(label: "everything.classic.files", qos: .userInitiated)
  var report: ((String) -> Void)?

  static let groups: [[(String, String, String)]] = [
    [("打开", "open", "arrow.up.forward.app"), ("在访达中显示", "reveal", "folder"),
     ("打开方式…", "openWith", "square.and.arrow.up"), ("快速查看", "preview", "eye"),
     ("显示简介", "info", "info.circle")],
    [("拷贝文件", "copy", "doc.on.doc"), ("拷贝路径", "paths", "link"),
     ("拷贝文件名", "names", "textformat"), ("拷贝到…", "copyTo", "doc.on.doc"),
     ("移到…", "moveTo", "arrow.right.to.line")],
    [("重命名…", "rename", "pencil"), ("在终端打开", "terminal", "terminal"),
     ("移到废纸篓…", "trash", "trash")],
  ]

  static func allows(_ action: String, count: Int, offline: Bool) -> Bool {
    guard count > 0 else { return false }
    if offline { return action == "names" || action == "paths" }
    if ["info", "rename", "terminal"].contains(action) { return count == 1 }
    return true
  }

  static func write(_ action: String, paths: [String], offline: Bool, to board: NSPasteboard) {
    guard allows(action, count: paths.count, offline: offline) else { return }
    board.clearContents()
    if action == "copy" {
      board.writeObjects(paths.map { fileURL($0) as NSURL })
    } else {
      let values = action == "names" ? paths.map { DisplayPath.name($0, offline: offline) } : paths
      board.setString(values.joined(separator: "\n"), forType: .string)
    }
  }

  func perform(_ action: String, paths: [String], offline: Bool, terminal: String,
    revalidate: @escaping (@escaping () -> Void) -> Void)
  {
    guard Self.allows(action, count: paths.count, offline: offline) else { return }
    if ["copy", "paths", "names"].contains(action) {
      Self.write(action, paths: paths, offline: offline, to: .general)
      return
    }
    guard !offline, paths.allSatisfy({ $0.hasPrefix("/") }) else { return }
    if ["copyTo", "moveTo", "rename", "trash"].contains(action), paths.contains("/") {
      report?("无法对磁盘根目录执行此操作。")
      return
    }
    let first = paths[0]
    switch action {
    case "open", "openWith":
      if paths.count > 50, !confirm("打开这 \(paths.count) 项？", detail: "每个项目都会在应用中打开。", button: "打开") {
        return
      }
      if action == "openWith" {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "用此应用打开"
        guard panel.runModal() == .OK, let app = panel.url else { return }
        revalidate { self.open(paths.map(fileURL), with: app) }
      } else {
        for path in paths where !NSWorkspace.shared.open(fileURL(path)) {
          report?("无法打开「\(path)」，文件可能已移动。")
        }
      }
    case "reveal": NSWorkspace.shared.activateFileViewerSelecting(paths.map(fileURL))
    case "preview": preview.show(paths)
    case "info": info(first)
    case "terminal":
      let app = terminal.isEmpty ? "/System/Applications/Utilities/Terminal.app" : terminal
      guard app.hasPrefix("/"), app.hasSuffix(".app") else { return }
      let url = fileURL(first)
      open([url.hasDirectoryPath ? url : url.deletingLastPathComponent()],
        with: URL(fileURLWithPath: app, isDirectory: true))
    case "rename":
      let alert = NSAlert()
      let field = NSTextField(string: (first as NSString).lastPathComponent)
      field.controlSize = .large
      field.font = BrandType.native(14)
      field.maximumNumberOfLines = 1
      field.cell?.usesSingleLineMode = true
      field.setAccessibilityLabel("新文件名")
      field.frame = NSRect(x: 0, y: 0, width: 340, height: max(28, field.intrinsicContentSize.height))
      alert.messageText = "重命名"
      alert.informativeText = first
      alert.accessoryView = field
      alert.addButton(withTitle: "重命名")
      alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
      alert.window.initialFirstResponder = field
      guard alert.runModal() == .alertFirstButtonReturn else { return }
      let name = field.stringValue
      revalidate { self.run { _ = try FileBatch.renameExclusive(path: first, name: name) } }
    case "copyTo", "moveTo":
      let move = action == "moveTo"
      let panel = NSOpenPanel()
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.canCreateDirectories = true
      panel.prompt = move ? "移到这里" : "拷贝到这里"
      panel.message = "选择 \(paths.count) 个项目的目标文件夹"
      guard panel.runModal() == .OK, let directory = panel.url else { return }
      revalidate { self.run { try FileBatch.transfer(paths, to: directory, move: move) } }
    case "trash":
      let title = paths.count == 1 ? "将「\((first as NSString).lastPathComponent)」移到废纸篓？" : "将这 \(paths.count) 项移到废纸篓？"
      guard confirm(title, detail: "可在访达的废纸篓中恢复。", button: "移到废纸篓", destructive: true) else { return }
      revalidate {
        self.run {
          for path in paths {
            try FileManager.default.trashItem(at: fileURL(path), resultingItemURL: nil)
          }
        }
      }
    default: break
    }
  }

  private func open(_ urls: [URL], with app: URL) {
    NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init()) { [weak self] _, error in
      if let error { DispatchQueue.main.async { self?.report?(error.localizedDescription) } }
    }
  }

  private func confirm(_ title: String, detail: String, button: String, destructive: Bool = false) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: button).hasDestructiveAction = destructive
    alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
    return alert.runModal() == .alertFirstButtonReturn
  }

  private func run(_ body: @escaping () throws -> Void) {
    queue.async { [weak self] in
      let result = Result { try body() }
      DispatchQueue.main.async {
        switch result {
        case .success: self?.report?("文件操作已完成")
        case .failure(let error): self?.report?(error.localizedDescription)
        }
      }
    }
  }

  private func info(_ path: String) {
    queue.async { [weak self] in
      let result = Result { try FileManager.default.attributesOfItem(atPath: path) }
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .failure(let error): self.report?(error.localizedDescription)
        case .success(let attributes):
          let panel = NSAlert()
          panel.messageText = (path as NSString).lastPathComponent
          var lines = [path]
          if attributes[.type] as? FileAttributeType == .typeRegular, let size = attributes[.size] as? Int64 {
            lines.append("大小　" + ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
          }
          for (key, label) in [(FileAttributeKey.creationDate, "创建日期"), (.modificationDate, "修改日期")] {
            if let date = attributes[key] as? Date {
              lines.append(label + "　" + DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))
            }
          }
          panel.informativeText = lines.joined(separator: "\n")
          panel.addButton(withTitle: "好")
          panel.runModal()
        }
      }
    }
  }
}
