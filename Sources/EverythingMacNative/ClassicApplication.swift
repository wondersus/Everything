import AppKit
import CNative
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The AppKit window for macOS before SwiftUI Observation. Engine ownership,
/// cancellation, snapshots and profile paths are shared with the newer window.
final class ClassicApplication: NSObject, NSApplicationDelegate, NSSearchFieldDelegate,
  NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation
{
  private let engine = Engine()
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 530),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  private let field = NSSearchField()
  private let table = NSTableView()
  private let status = NSTextField(labelWithString: "正在准备搜索…")
  private let retryScan = NSButton(title: "重新扫描", target: nil, action: nil)
  private let folders = NSButton(checkboxWithTitle: "仅显示文件夹", target: nil, action: nil)
  private let accessReminder = FullDiskAccessReminder()
  private let accessWarning = NSButton()
  private var accessObservation: AnyCancellable?
  private var waitingForGrant = false
  private var timer: Timer?
  private var lock: Int32 = -1
  private var quitting = false
  private var busy = false
  private var scopeUpdating = false
  private var polling = false
  private var ready = false
  private var readOnly = false
  private var offlineCatalog = false
  private var preferences: [String: Any] = [:]
  private var preferencesWritable = true
  private var hidden: [String] = []
  private var generation: UInt64 = 0
  private var displayed: UInt64 = 0
  private var total = 0
  private var pages: [Int: [Row]] = [:]
  private var pending: Set<Int> = []
  private var searchWork: DispatchWorkItem?
  private var checkOutput: String? { AppProfile.argument("--classic-check") }
  private var sortKey: String { SavedSearchSort.key(in: preferences) }
  private var relevanceSorting: Bool { sortKey == SavedSearchSort.relevance }

  @MainActor static func run() {
    let application = NSApplication.shared
    let delegate = ClassicApplication()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { application.run() }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    buildWindow()
    buildMenu()
    window.center()
    showWindow()
    do {
      if checkOutput == nil {
        try FileManager.default.createDirectory(atPath: AppProfile.directory, withIntermediateDirectories: true)
        lock = Darwin.open(AppProfile.directory + "/instance.lock", O_CREAT | O_WRONLY, 0o600)
        guard lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0 else {
          NSRunningApplication.runningApplications(withBundleIdentifier: "local.everything.finder")
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })?.activate()
          NSApp.terminate(nil)
          return
        }
        accessReminder.start(in: window)
        try IndexLocation.migrate(in: AppProfile.directory)
        do { _ = try decode(cn_ipc_start(AppProfile.directory + "/search.sock")) }
        catch { Log.app.error("Local query interface unavailable: \(error.localizedDescription, privacy: .public)") }
        if FileManager.default.fileExists(atPath: AppProfile.preferences.path) {
          if let values = readDictionary(AppProfile.preferences) { preferences = values }
          else { preferencesWritable = false }
        }
        hidden = readDictionary(URL(fileURLWithPath: AppProfile.directory + "/search-library.json"))?["omitted"] as? [String] ?? []
      }
    } catch {
      status.stringValue = error.localizedDescription
      return
    }
    let grants = checkOutput == nil ? PersonalFolderAccess.confirmedMask() : 0
    engine.configureLocalSearch(checkOutput == nil && (preferences["localSearchEnabled"] as? Bool ?? true), granted: grants) {
      [weak self] _ in
      guard let self, !self.quitting else { return }
      if let file = AppProfile.argument("--index") { self.openIndex(file, readOnly: true) }
      else if FileManager.default.fileExists(atPath: AppProfile.index) { self.openIndex(AppProfile.index, readOnly: false) }
      else { self.rescan() }
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    showWindow()
    return true
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    showWindow()
    for url in urls {
      if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
        .first(where: { $0.name == "q" || $0.name == "query" })?.value,
        url.scheme == "everything" || url.scheme == "wanxun"
      {
        field.stringValue = query
        submit()
      } else if url.isFileURL && url.pathExtension.lowercased() == "efu" && ready {
        openIndex(url.path, readOnly: true)
      }
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    quitting = true
    timer?.invalidate()
    searchWork?.cancel()
    engine.close(save: ready && !readOnly) { [weak self] error in
      if let error {
        self?.quitting = false
        self?.status.stringValue = error.localizedDescription
      }
      sender.reply(toApplicationShouldTerminate: error == nil)
    }
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    if lock >= 0 { Darwin.close(lock) }
  }

  @MainActor private func buildWindow() {
    window.title = "Everything"
    window.minSize = NSSize(width: 480, height: 320)
    window.isReleasedWhenClosed = false
    field.placeholderString = "搜索文件名、路径或表达式…"
    field.font = BrandType.native(15)
    field.controlSize = .large
    field.delegate = self
    field.target = self
    field.action = #selector(openSelected)
    folders.target = self
    folders.action = #selector(searchNow)
    let brand = NSImageView()
    brand.image = Bundle.main.image(forResource: "Brand-64") ?? NSApp.applicationIconImage
    brand.imageScaling = .scaleProportionallyUpOrDown
    brand.setAccessibilityLabel("Everything")
    accessWarning.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
    accessWarning.imagePosition = .imageOnly
    accessWarning.isBordered = false
    accessWarning.contentTintColor = NSColor(BrandType.accent)
    accessWarning.toolTip = "完全磁盘访问权限提醒"
    accessWarning.setAccessibilityLabel("完全磁盘访问权限提醒")
    accessWarning.setAccessibilityIdentifier("full-disk-access-reminder")
    accessWarning.target = self
    accessWarning.action = #selector(showAccessReminder)
    let brandGroup = NSStackView(views: [brand, accessWarning])
    brandGroup.spacing = 2
    NSLayoutConstraint.activate([
      brand.widthAnchor.constraint(equalToConstant: 32), brand.heightAnchor.constraint(equalToConstant: 32),
      accessWarning.widthAnchor.constraint(equalToConstant: 26), accessWarning.heightAnchor.constraint(equalToConstant: 26)
    ])
    accessObservation = accessReminder.$needsAttention.sink { [weak self] needed in
      self?.accessWarning.isHidden = !needed
    }
    let toolbar = NSStackView(views: [brandGroup, field, folders])
    toolbar.spacing = 12
    for (key, title, minimum, width) in [("name", "名称", 120.0, 300.0), ("path", "位置", 150, 380)] {
      let column = NSTableColumn(identifier: .init(key))
      column.title = title
      column.minWidth = minimum
      column.width = width
      table.addTableColumn(column)
    }
    table.usesAlternatingRowBackgroundColors = true
    table.rowHeight = 25
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(openClicked)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    let privacy = NSButton(title: "搜索范围…", target: self, action: #selector(showPrivacy))
    privacy.bezelStyle = .rounded
    status.lineBreakMode = .byTruncatingTail
    status.textColor = .secondaryLabelColor
    retryScan.target = self
    retryScan.action = #selector(rescan)
    retryScan.isHidden = true
    let footer = NSStackView(views: [status, retryScan, privacy])
    footer.distribution = .fill
    status.setContentHuggingPriority(.defaultLow, for: .horizontal)
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let content = NSStackView(views: [toolbar, scroll, footer])
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 9
    content.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
    for view in [toolbar, scroll, footer] {
      view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -28).isActive = true
    }
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    window.contentView = content
    if checkOutput == nil { window.setFrameAutosaveName("EverythingClassicWindow") }
  }

  private func buildMenu() {
    let menu = NSMenu()
    func addMenu(_ title: String, _ rows: [(String, Selector, String)]) {
      let header = NSMenuItem()
      header.submenu = NSMenu(title: title)
      menu.addItem(header)
      for (caption, selector, shortcut) in rows {
        let item = header.submenu!.addItem(withTitle: caption, action: selector, keyEquivalent: shortcut)
        item.target = selector == #selector(NSApplication.terminate(_:)) ? NSApp : self
      }
    }
    addMenu("Everything", [("退出 Everything", #selector(NSApplication.terminate(_:)), "q")])
    addMenu("文件", [("打开", #selector(openSelected), "o"), ("在访达中显示", #selector(revealSelected), "r"),
      ("拷贝路径", #selector(copyPath), ""), ("打开索引或 EFU…", #selector(chooseIndex), "O"),
      ("返回本机索引", #selector(openLocalIndex), ""), ("重新扫描", #selector(rescan), "")])
    addMenu("搜索", [("定位搜索框", #selector(focusSearch), "f"),
      ("切换文件夹筛选", #selector(toggleFolders), ""), ("按相关性排序", #selector(toggleRelevance), "")])
    addMenu("帮助", [("完全磁盘访问指南…", #selector(showAccessReminder), "")])
    NSApp.mainMenu = menu
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(toggleRelevance) { menuItem.state = relevanceSorting ? .on : .off }
    return true
  }

  private func showWindow() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    focusSearch()
  }

  @objc private func focusSearch() { window.makeFirstResponder(field) }
  @MainActor @objc private func showAccessReminder() {
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    accessReminder.present()
  }
  @objc private func toggleFolders() {
    folders.state = folders.state == .on ? .off : .on
    submit()
  }
  @objc private func searchNow() { submit() }
  @objc private func toggleRelevance() {
    let enabled = !relevanceSorting
    preferences["sortKey"] = enabled ? SavedSearchSort.relevance : ""
    preferences["sortAscending"] = !enabled
    if checkOutput == nil && preferencesWritable {
      do {
        try JSONSerialization.data(withJSONObject: preferences, options: [.prettyPrinted, .sortedKeys])
          .write(to: AppProfile.preferences, options: .atomic)
      } catch { status.stringValue = error.localizedDescription }
    }
    submit()
  }

  @objc private func showPrivacy() {
    guard !waitingForGrant, !busy else { return }
    let panel = NSAlert()
    panel.messageText = "本地搜索范围"
    panel.informativeText = "选择要授权的目录。允许后会将它加入本机索引，并更新搜索结果。"
    let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 180, height: 28))
    let choices = PersonalFolder.allCases
    menu.addItems(withTitles: choices.map(\.title))
    panel.accessoryView = menu
    panel.addButton(withTitle: "授权所选目录…")
    panel.addButton(withTitle: "关闭")
    panel.beginSheetModal(for: window) { [weak self] result in
      guard let self, result == .alertFirstButtonReturn, choices.indices.contains(menu.indexOfSelectedItem) else { return }
      let folder = choices[menu.indexOfSelectedItem]
      self.waitingForGrant = true
      PersonalFolderAccess.request(folder) { outcome in
        self.waitingForGrant = false
        switch outcome {
        case .success:
          guard !self.busy, !self.quitting, self.preferences["localSearchEnabled"] as? Bool != false else {
            self.status.stringValue = "已保存\(folder.title)授权"
            return
          }
          self.status.stringValue = "正在将\(folder.title)加入索引…"
          self.openIndex(AppProfile.index, readOnly: false, activatingFolder: folder)
        case .failure(let error): self.status.stringValue = error.localizedDescription
        }
      }
    }
  }

  @objc private func chooseIndex() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["db", "efu"].compactMap { UTType(filenameExtension: $0) }
    panel.beginSheetModal(for: window) { [weak self] response in
      if response == .OK, let path = panel.url?.path { self?.openIndex(path, readOnly: true) }
    }
  }

  @objc private func openLocalIndex() {
    if FileManager.default.fileExists(atPath: AppProfile.index) { openIndex(AppProfile.index, readOnly: false) }
    else { rescan() }
  }

  private func openIndex(_ path: String, readOnly: Bool, activatingFolder: PersonalFolder? = nil) {
    guard !busy else { return }
    busy = true
    retryScan.isHidden = true
    if !ready { status.stringValue = "正在打开索引，可先输入文件名或路径…" }
    engine.open(path, keepCurrent: ready, saveCurrent: ready && !self.readOnly, updatePersonalScope: !readOnly,
      activatingFolder: activatingFolder) { [weak self] result in
      guard let self, !self.quitting else { return }
      self.busy = false
      switch result {
      case .success(let reply):
        self.offlineCatalog = (path as NSString).pathExtension.lowercased() == "efu"
        self.accept(reply, readOnly: readOnly)
        if reply.privacy_expanded == true && !readOnly { self.rescan() }
      case .failure(let error):
        if activatingFolder != nil, !self.ready, case OpenIndexError.open = error {
          self.rescan()
          return
        }
        self.status.stringValue = error.localizedDescription
        self.finishCheck(error: error.localizedDescription)
      }
    }
  }

  @objc private func rescan() {
    guard !busy, checkOutput == nil else { return }
    busy = true
    retryScan.isHidden = true
    showScanProgress(0)
    let root = preferences["root"] as? String ?? "/"
    engine.scan(root: root, ignores: lines("ignores"), includes: lines("includes"), patterns: lines("patterns"),
      progress: { [weak self] count in self?.showScanProgress(count) }) {
      [weak self] result in
      guard let self, !self.quitting else { return }
      self.busy = false
      switch result {
      case .success(let reply) where reply.status == "ok":
        self.offlineCatalog = false
        self.accept(reply, readOnly: false)
      case .failure(let error):
        self.status.stringValue = error.localizedDescription
        self.retryScan.isHidden = self.ready
      default:
        self.status.stringValue = "扫描已取消"
        self.retryScan.isHidden = self.ready
      }
    }
  }

  private func showScanProgress(_ count: Int) {
    status.stringValue = ready
      ? "正在更新索引 · \(count.formatted()) 项"
      : "正在建立索引 · \(count.formatted()) 项 · 可先输入关键词"
  }

  private func accept(_ reply: Reply, readOnly: Bool) {
    self.readOnly = readOnly
    scopeUpdating = reply.scope_updating == true
    ready = true
    timer?.invalidate()
    if !readOnly {
      engine.perform({ handle in
        _ = try decode(cn_watch(handle, true, AppProfile.index))
        return try decode(cn_checkpoint(handle, false))
      }) { [weak self] result in
        if case .failure(let error) = result { self?.status.stringValue = error.localizedDescription }
      }
      timer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in self?.poll() }
    }
    if checkOutput != nil {
      field.stringValue = "coding"
      folders.state = .on
    }
    submit()
    if scopeUpdating { poll() }
  }

  private func poll() {
    guard ready, !readOnly, !busy, !polling, !quitting else { return }
    polling = true
    engine.perform({ try decode(cn_poll($0, 0, false)) }) { [weak self] result in
      guard let self else { return }
      self.polling = false
      guard !self.busy, !self.quitting, !self.readOnly else { return }
      if case .success(let reply) = result {
        let wasUpdating = self.scopeUpdating
        self.scopeUpdating = reply.scope_updating == true
        if reply.needs_rescan == true {
          if wasUpdating { self.rescan(); return }
          self.status.stringValue = "索引需要重新扫描"
        }
        if self.scopeUpdating {
          let delay = reply.applying == true ? 5 : 50
          DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in self?.poll() }
        }
        if (reply.changed == true || reply.scope_published == true || (wasUpdating && !self.scopeUpdating)),
          self.searchWork == nil { self.submit() }
      }
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
    generation &+= 1
    cn_cancel()
    searchWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.submit() }
    searchWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20), execute: work)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard !textView.hasMarkedText(), selector == #selector(NSResponder.moveDown(_:)), total > 0 else { return false }
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    window.makeFirstResponder(table)
    return true
  }

  private func submit() {
    searchWork?.cancel()
    searchWork = nil
    guard ready && !quitting else { return }
    generation &+= 1
    let ticket = generation
    let key = sortKey
    let sort = jsonString(["key": key.isEmpty ? "automatic" : key,
      "direction": key == SavedSearchSort.relevance || preferences["sortAscending"] as? Bool == false ? "desc" : "asc"])
    engine.search(query: field.stringValue, directory: "", sensitive: false, generation: ticket,
      sort: sort, category: folders.state == .on ? "folder:" : "", omitted: hidden) { [weak self] result in
      guard let self, !self.quitting, ticket == self.generation else { return }
      switch result {
      case .success(let (reply, rows)) where reply.status == "ok":
        self.displayed = ticket
        self.pages = [0: rows]
        self.pending = []
        self.total = reply.total ?? 0
        self.table.deselectAll(nil)
        self.table.reloadData()
        if self.total > 0 { self.table.scrollRowToVisible(0) }
        self.status.stringValue = self.total == 0 && (self.busy || self.scopeUpdating)
          ? "正在更新索引" : "\(self.total) 个结果"
        if self.checkOutput != nil {
          guard key == SavedSearchSort.relevance else {
            self.finishCheck(error: "The AppKit window did not default to relevance sorting")
            return
          }
          let first = rows.first
          let exact = first?.is_directory == true && first.map {
            DisplayPath.parts($0.path, offline: self.offlineCatalog).name
          } == "Coding"
          let safe = !self.offlineCatalog || self.localFileURL(for: first) == nil
          self.finishCheck(error: exact && safe ? nil : "Incorrect folder order or file action for the active index")
        }
      case .failure(let error):
        self.status.stringValue = error.localizedDescription
        self.finishCheck(error: error.localizedDescription)
      default: break
      }
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { total }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column else { return nil }
    let label = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTextField
      ?? NSTextField(labelWithString: "")
    label.identifier = column.identifier
    label.font = BrandType.native(13)
    label.lineBreakMode = .byTruncatingMiddle
    if let entry = rowAt(row) {
      if column.identifier.rawValue == "name" {
        let name = DisplayPath.name(entry.path, offline: offlineCatalog)
        label.stringValue = (entry.is_directory ? "▸  " : "") + name
      } else {
        let parent = DisplayPath.parent(entry.path, offline: offlineCatalog)
        label.stringValue = DisplayPath.readable(parent, root: "/", offline: offlineCatalog)
      }
    } else {
      label.stringValue = ""
      loadPage(row / 128 * 128)
    }
    return label
  }

  private func rowAt(_ row: Int) -> Row? {
    guard row >= 0, let page = pages[row / 128 * 128], page.indices.contains(row % 128) else { return nil }
    return page[row % 128]
  }

  private func loadPage(_ start: Int) {
    let ticket = displayed
    guard displayed == generation, pending.insert(start).inserted else { return }
    engine.rows(generation: ticket, start: start) { [weak self] rows in
      guard let self, self.displayed == ticket, self.generation == ticket else { return }
      self.pending.remove(start)
      guard !rows.isEmpty else { return }
      self.pages[start] = rows
      if self.pages.count > 8, let farthest = self.pages.keys.max(by: { abs($0-start) < abs($1-start) }) {
        self.pages.removeValue(forKey: farthest)
      }
      self.table.reloadData(forRowIndexes: IndexSet(integersIn: start..<(start + rows.count)),
        columnIndexes: IndexSet(integersIn: 0..<self.table.numberOfColumns))
    }
  }

  private var selection: Row? {
    guard displayed == generation else { return nil }
    return rowAt(table.selectedRow)
  }
  private func localFileURL(for row: Row?) -> URL? {
    guard !offlineCatalog, let row else { return nil }
    return URL(fileURLWithPath: row.path, isDirectory: row.is_directory)
  }
  @objc private func openClicked() {
    if table.clickedRow >= 0, let url = localFileURL(for: selection) { NSWorkspace.shared.open(url) }
  }
  @objc private func openSelected() {
    guard displayed == generation, let url = localFileURL(for: selection ?? rowAt(0)) else { return }
    NSWorkspace.shared.open(url)
  }
  @objc private func revealSelected() {
    if let url = localFileURL(for: selection) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }
  @objc private func copyPath() {
    if let selection {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(selection.path, forType: .string)
    }
  }

  private func readDictionary(_ file: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
  private func lines(_ key: String) -> [String] {
    (preferences[key] as? String ?? "").split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  private func finishCheck(error: String?) {
    guard let checkOutput else { return }
    let data: [String: Any] = ["error": error as Any? ?? NSNull(), "rows": total, "version": ProcessInfo.processInfo.operatingSystemVersionString]
    try? JSONSerialization.data(withJSONObject: data).write(to: URL(fileURLWithPath: checkOutput))
    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in NSApp.terminate(nil) }
  }
}
