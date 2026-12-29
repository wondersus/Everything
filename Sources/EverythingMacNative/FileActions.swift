import AppKit
import Darwin
import Quartz

func fileURL(_ path: String) -> URL { URL(fileURLWithPath: path) }

final class PreviewController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
  /// Quick Look shows at most this many selected items.
  static let limit = 1_000
  private(set) var urls: [URL] = []
  private(set) var followsSelection = true
  private(set) var requested = false
  var active: Bool { requested || isVisible }

  // Space toggles intent immediately, even while the engine is resolving a click.
  // A stale selection reply must never reopen a dismissed panel.
  func requestSelection() {
    requested = true
    followsSelection = true
  }
  func followSelection(_ paths: [String]) {
    guard followsSelection, active else { return }
    guard !paths.isEmpty else { hide(); return }
    if requested { show(paths) } else { update(paths) }
  }
  var navigate: ((String) -> Void)?
  weak var table: ResultsView?
  private var placementFallback: DispatchWorkItem?

  // Quick Look resolves the actual content type. Avoid a synchronous filesystem
  // probe per selected path when constructing its file URLs on the main thread.
  private func items(_ paths: [String]) -> [URL] {
    paths.prefix(Self.limit).map { URL(fileURLWithPath: $0, isDirectory: false) }
  }

  func show(_ paths: [String], followsSelection: Bool = true) {
    requested = false
    guard !paths.isEmpty, let panel = QLPreviewPanel.shared() else { return }
    self.followsSelection = followsSelection
    if panel.isVisible {
      update(paths)
      panel.makeKeyAndOrderFront(nil)
      return
    }
    placementFallback?.cancel()
    guard #available(macOS 26, *), !panel.isInFullScreenMode else {
      urls = items(paths)
      panel.makeKeyAndOrderFront(nil)
      return
    }
    // On Tahoe and later, opening with a new item can synchronously wait for
    // its provider. Let the responder take control first, then load the item.
    urls.removeAll(keepingCapacity: true)
    panel.makeKeyAndOrderFront(nil)
    urls = items(paths)
    guard panel.isVisible, panel.dataSource === self else {
      panel.makeKeyAndOrderFront(nil)
      return
    }
    // Quick Look animates a previous/default frame before it knows the item's
    // dimensions, even with alphaValue = 0. Keep only that empty frame offscreen.
    if !panel.isInFullScreenMode, let right = NSScreen.screens.map({ $0.frame.maxX }).max() {
      let origin = panel.frame.origin
      panel.setFrameOrigin(NSPoint(x: right + panel.frame.width, y: origin.y))
      let fallback = DispatchWorkItem { [weak self, weak panel] in
        guard let self, let panel, panel.dataSource === self, panel.isVisible,
          !panel.isInFullScreenMode,
          !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) else { return }
        let original = NSRect(origin: origin, size: panel.frame.size)
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(original) }) {
          panel.setFrameOrigin(origin)
        } else {
          panel.center()
        }
      }
      placementFallback = fallback
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350), execute: fallback)
    }
    panel.reloadData()
  }
  var isVisible: Bool {
    QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true
  }
  func hide() {
    requested = false
    placementFallback?.cancel()
    if isVisible { QLPreviewPanel.shared()?.orderOut(nil) }
  }
  func update(_ paths: [String]) {
    guard isVisible, let panel = QLPreviewPanel.shared(), panel.dataSource === self else { return }
    guard !paths.isEmpty else { hide(); return }
    let next = items(paths)
    guard next != urls else { return }
    urls = next
    panel.reloadData()
  }

  // Only use an already drawn icon belonging to this exact file. Never force
  // creation of offscreen rows or start an icon request during the transition.
  private func sourceIcon(_ item: QLPreviewItem?) -> NSImageView? {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      let table, let path = item?.previewItemURL?.path, table.window?.isVisible == true else { return nil }
    let column = table.column(withIdentifier: .init("Name"))
    let visible = table.rows(in: table.visibleRect)
    guard column >= 0, visible.location != NSNotFound else { return nil }
    for row in visible.location..<NSMaxRange(visible) where table.isRowSelected(row) {
      guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) as? ResultCell,
        cell.representedPath == path, let icon = cell.imageView, icon.image != nil,
        !icon.visibleRect.isEmpty else { continue }
      return icon
    }
    return nil
  }
  func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
    guard let icon = sourceIcon(item), let window = icon.window else { return .zero }
    return window.convertToScreen(icon.convert(icon.bounds, to: nil))
  }
  func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!,
    contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
    guard let image = sourceIcon(item)?.image else { return nil }
    contentRect?.pointee = NSRect(origin: .zero, size: image.size)
    return image
  }
  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    urls.indices.contains(index) ? urls[index] as NSURL : nil
  }
  func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
    guard event.type == .keyDown else { return false }
    if event.keyCode == 49 && event.isARepeat { return true }
    guard followsSelection else { return false }
    if event.keyCode == 125 || event.keyCode == 126 {
      navigate?(event.keyCode == 125 ? "down" : "up")
      return true
    }
    return false
  }
}
final class PreviewResponder: NSResponder {
  let preview: PreviewController
  init(preview: PreviewController) {
    self.preview = preview
    super.init()
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = preview
    panel.delegate = preview
  }
  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = nil
    panel.delegate = nil
  }
}

@available(macOS 14, *)
final class FileActions {
  weak var model: Model?
  let preview = PreviewController()
  let queue = DispatchQueue(label: "everything.mac.file-actions", qos: .userInitiated)
  let trashItem: (URL) throws -> Void
  /// Asked before opening or trashing more than `confirmationThreshold` items.
  let confirmLarge: (_ action: String, _ count: Int) -> Bool
  static let confirmationThreshold = 50
  let pasteboard: NSPasteboard
  /// File operations finished (successfully or not) and when the last one did.
  private(set) var completedActions = 0
  private(set) var lastCompletedAt = 0.0
  /// An action requested while the selection was loading; replaced by a newer request.
  private var pendingAction: DispatchWorkItem? {
    didSet { oldValue?.cancel() }
  }
  init(_ model: Model, trashItem: @escaping (URL) throws -> Void = {
    try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
  }, confirmLarge: @escaping (String, Int) -> Bool = FileActions.askToConfirm,
    pasteboard: NSPasteboard = .general) {
    self.model = model
    self.trashItem = trashItem
    self.confirmLarge = confirmLarge
    self.pasteboard = pasteboard
    preview.navigate = { [weak model] in model?.tableAction?($0) }
  }
  func perform(_ action: String, paths explicitPaths: [String]? = nil) {
    perform(action, paths: explicitPaths, confirmed: false)
  }
  private func perform(_ action: String, paths explicitPaths: [String]?, confirmed: Bool) {
    guard let model = model else { return }
    pendingAction = nil
    if model.offlineCatalog && !["paths", "names", "omit"].contains(action) {
      model.error = "这条记录来自离线清单，可以复制路径或导出清单。"
      return
    }
    if model.error == "Selection is loading; try again." { model.error = nil }
    if action == "preview", explicitPaths == nil {
      if preview.active { preview.hide(); return }
      guard model.selectionLoading || model.selectionCount > 0 else { return }
      preview.requestSelection()
      if !model.selectionLoading { model.refreshPreview(revalidate: true) }
      return
    }
    // Every file action (double-click, F2, F8, F9, copy) waits for a click's
    // queued selection instead of failing while the engine is busy.
    if explicitPaths == nil, model.selectionLoading {
      let selection = model.selectionEpoch
      let index = model.indexEpoch
      let generation = model.generation
      let work = DispatchWorkItem { [weak self, weak model] in
        guard let self = self, let model = model else { return }
        self.pendingAction = nil
        guard !model.closed, model.activeTab == "files",
          model.selectionEpoch == selection, model.indexEpoch == index,
          model.generation == generation else { return }
        self.perform(action)
      }
      pendingAction = work
      // Resume on the next main turn, after the selection reply has been applied.
      model.selectionDidLoad = { [weak model] in
        model?.selectionDidLoad = nil
        DispatchQueue.main.async(execute: work)
      }
      return
    }
    guard let paths = explicitPaths else {
      guard model.selectionCount > 0 else { return }
      // F9 needs only the first selected path, already retained by the UI.
      // Resolving row positions again races with live index/search updates and
      // needlessly expands large selections just to open one terminal window.
      if action == "terminal", let path = model.selectedPaths.first {
        perform(action, paths: [path], confirmed: false)
        return
      }
      // Ask for confirmation on large Open before materializing all paths.
      if action == "open", model.selectionCount > Self.confirmationThreshold {
        let selection = model.selectionEpoch
        let index = model.indexEpoch
        let generation = model.generation
        guard confirmLarge(action, model.selectionCount) else { return }
        guard !model.closed, model.selectionEpoch == selection,
          model.indexEpoch == index, model.generation == generation else { return }
        model.resolveSelection(limit: 0) { [weak self] paths in
          self?.perform(action, paths: paths, confirmed: true)
        }
        return
      }
      // Trashing a folder trashes what it holds, so check the top-level count
      // in Rust before materializing all paths for a large Trash prompt.
      if action == "trash" {
        let selection = model.selectionEpoch
        let index = model.indexEpoch
        let generation = model.generation
        model.resolveTopSelection(limit: Self.confirmationThreshold) { [weak self, weak model] paths, count in
          guard let self = self, let model = model, !model.closed,
            model.selectionEpoch == selection, model.indexEpoch == index,
            model.generation == generation else { return }
          if let paths {
            self.perform(action, paths: paths, confirmed: true)
            return
          }
          guard count > 0, self.confirmLarge(action, count) else { return }
          guard !model.closed, model.selectionEpoch == selection,
            model.indexEpoch == index, model.generation == generation else { return }
          model.resolveSelection(limit: 0, topLevel: true) { [weak self] paths in
            self?.perform(action, paths: paths, confirmed: true)
          }
        }
        return
      }
      let limit = action == "commander" ? 1 : 0
      model.resolveSelection(limit: limit, topLevel: ["copyTo", "moveTo"].contains(action)) { [weak self] paths in
        self?.perform(action, paths: paths, confirmed: false)
      }
      return
    }
    guard !paths.isEmpty else { return }
    // URLs are built only for actions that need them.
    switch action {
    case "open":
      guard confirmed || paths.count <= Self.confirmationThreshold
        || confirmLarge(action, paths.count) else { return }
      var opened: [String] = []
      for url in paths.map(fileURL) {
        if NSWorkspace.shared.open(url) { opened.append(url.path) }
        else { model.error = "无法打开「\(url.path)」，文件可能已移动。" }
      }
      model.library.recordOpen(opened)
    case "omit": model.library.omit(paths); model.submit()
    case "reveal": NSWorkspace.shared.activateFileViewerSelecting(paths.map(fileURL))
    case "preview":
      if preview.isVisible {
        preview.hide()
      } else {
        preview.show(paths)
      }
    case "copy":
      pasteboard.clearContents()
      pasteboard.writeObjects(paths.map { fileURL($0) as NSURL })
    case "paths", "names":
      pasteboard.clearContents()
      pasteboard.setString(
        action == "paths"
          ? paths.joined(separator: "\n")
          : paths.map { model.offlineCatalog ? ($0.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent : ($0 as NSString).lastPathComponent }.joined(separator: "\n"),
        forType: .string)
    case "rename":
      if paths.count == 1 { rename(paths) }
      else { model.batchPaths = paths; model.batchOpen = true }
    case "copyTo", "moveTo": chooseTransfer(paths, move: action == "moveTo")
    case "openWith": chooseApplication(paths)
    case "trash":
      guard confirmed || paths.count <= Self.confirmationThreshold
        || confirmLarge(action, paths.count) else { return }
      let trashItem = self.trashItem
      runRemoving {
        // One failure must not leave the rest of the selection behind.
        var trashed: [String] = []
        var failures: [Error] = []
        for path in paths {
          do {
            try trashItem(fileURL(path))
            trashed.append(path)
          } catch { failures.append(error) }
        }
        let error = failures.first.map {
          messageError(
            "Moved \(trashed.count) of \(paths.count) items to the Trash. \($0.localizedDescription)")
        }
        return (trashed, error)
      }
    case "terminal":
      let app = model.prefs.terminalApplication
      run {
        let url = fileURL(paths[0])
        let directory =
          (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
          ? url : url.deletingLastPathComponent()
        guard app.hasPrefix("/"), app.hasSuffix(".app"), FileManager.default.fileExists(atPath: app)
        else { throw messageError("请在设置中选择已安装的终端应用。") }
        try Self.launch(["-a", app, directory.path])
      }
    case "commander":
      run {
        try Self.launch(["-n", "-a", "Double Commander", "--args", "--client", "-T", paths[0]])
      }
    default: break
    }
  }
  func rename(_ paths: [String]) {
    guard paths.count == 1, let model = model else { return }
    let url = fileURL(paths[0])
    let alert = NSAlert()
    alert.messageText = "重命名"
    alert.informativeText = url.path
    let field = NSTextField(string: url.lastPathComponent)
    field.font = BrandType.native(14)
    field.frame = NSRect(x: 0, y: 0, width: 380, height: 24)
    alert.accessoryView = field
    alert.addButton(withTitle: "重命名")
    alert.addButton(withTitle: "取消")
    alert.window.initialFirstResponder = field
    // The field has an editor only once the modal alert makes it first responder,
    // which selects the whole name; then select the name without its extension.
    // A run loop block runs inside the modal loop, even when this was called from
    // the main queue, whose next block would wait for the alert to close.
    let baseName = NSRange(
      location: 0, length: (url.deletingPathExtension().lastPathComponent as NSString).length)
    RunLoop.main.perform(inModes: [.modalPanel]) {
      (field.currentEditor() as? NSTextView)?.setSelectedRange(baseName)
    }
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = field.stringValue
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
      model.error = "请输入有效文件名。"
      return
    }
    run { _ = try Self.renameExclusive(path: url.path, name: name) }
  }
  static func renameExclusive(path: String, name: String) throws -> String {
    try FileBatch.renameExclusive(path: path, name: name)
  }

  /// Items inside a selected folder go to the Trash with that folder.
  static func askToConfirm(_ action: String, _ count: Int) -> Bool {
    let alert = NSAlert()
    if action == "trash" {
      alert.messageText = "将这 \(count) 项移到废纸篓？"
      alert.informativeText = "可在访达的废纸篓中恢复。"
      alert.addButton(withTitle: "移到废纸篓")
    } else {
      alert.messageText = "打开这 \(count) 项？"
      alert.informativeText = "每个项目将由其默认应用打开。"
      alert.addButton(withTitle: "打开")
    }
    alert.addButton(withTitle: "取消")
    return alert.runModal() == .alertFirstButtonReturn
  }
  func run(_ operation: @escaping () throws -> Void) {
    runRemoving {
      do {
        try operation()
        return ([], nil)
      } catch { return ([], error) }
    }
  }
  /// Runs a file operation off the main thread. Paths it reports as removed leave
  /// the index at once, so results update without waiting for the filesystem events
  /// that confirm them.
  func runRemoving(_ operation: @escaping () -> (removed: [String], error: Error?)) {
    queue.async { [weak self] in
      let (removed, error) = operation()
      DispatchQueue.main.async {
        self?.completedActions += 1
        self?.lastCompletedAt = ProcessInfo.processInfo.systemUptime
        guard let model = self?.model, !model.closed else { return }
        if !removed.isEmpty { model.applyRemovals(removed) }
        if let error = error {
          model.error = error.localizedDescription
          return
        }
        model.status = "文件操作已完成"
        if removed.isEmpty {
          model.refreshPending = true
          model.poll()
        }
      }
    }
  }
  static func launch(_ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = arguments
    let error = Pipe()
    process.standardError = error
    try process.run()
    let data = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
      throw messageError(String(data: data, encoding: .utf8) ?? "Application could not be opened.")
    }
  }
}
