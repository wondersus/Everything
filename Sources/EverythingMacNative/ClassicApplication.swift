import AppKit
import CNative
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The AppKit window for macOS before SwiftUI Observation. Engine ownership,
/// cancellation, snapshots and profile paths are shared with the newer window.
final class ClassicApplication: NSObject, NSApplicationDelegate, NSSearchFieldDelegate,
  NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation, NSDraggingSource, NSMenuDelegate
{
  private let engine = Engine()
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 530),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  private let field = NSSearchField()
  private let table = ResultsView()
  private let actions = ClassicFileActions()
  private let icons = FileIcons()
  private var iconRefreshQueued = false
  private var previewResponder: PreviewResponder?
  private var selectionEpoch: UInt64 = 0
  private var confirmedEpoch: UInt64?
  private var contextEpoch: UInt64?
  private var replacingRows = false
  private var indicatedSort: String?
  private var highlights: [String] = []
  private var fuzzyHighlights = FuzzyHighlights()
  private var fetchingMetadata: [Int: RowMetadataOperation] = [:]
  private let metadataQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 2
    queue.qualityOfService = .utility
    return queue
  }()
  private let sizes = ByteCountFormatter()
  private let dates: DateFormatter = {
    let dates = DateFormatter()
    dates.timeStyle = .short
    dates.dateStyle = .short
    return dates
  }()
  private let status = NSTextField(labelWithString: "正在准备搜索…")
  private let retryScan = NSButton(title: "重新扫描", target: nil, action: nil)
  private let privacy = NSButton(title: "搜索范围…", target: nil, action: nil)
  private let folders = NSButton(title: "文件夹", target: nil, action: nil)
  private let fuzzy = NSButton(title: "模糊搜索", target: nil, action: nil)
  private let accessReminder = FullDiskAccessReminder()
  private let accessWarning = NSButton()
  private var accessObservation: AnyCancellable?
  private var waitingForGrant = false { didSet { privacy.isEnabled = !busy && !waitingForGrant } }
  private var timer: Timer?
  private var lock: Int32 = -1
  private var quitting = false
  private var busy = false { didSet { privacy.isEnabled = !busy && !waitingForGrant } }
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
    fuzzy.state = preferences["defaultFuzzy"] as? Bool == true ? .on : .off
    updateSearchPrompt()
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
    metadataQueue.cancelAllOperations()
    actions.preview.hide()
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
    field.controlSize = .large
    field.font = BrandType.native(15)
    field.delegate = self
    field.sendsWholeSearchString = true
    field.setAccessibilityLabel("搜索文件")
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.widthAnchor.constraint(greaterThanOrEqualToConstant: 116).isActive = true
    for (button, symbol) in [(folders, "folder"), (fuzzy, "text.magnifyingglass")] {
      button.setButtonType(.pushOnPushOff)
      button.controlSize = .large
      button.bezelStyle = .rounded
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      button.imagePosition = .imageLeading
      button.target = self
    }
    folders.action = #selector(searchNow)
    folders.toolTip = "仅显示文件夹"
    folders.setAccessibilityLabel("仅显示文件夹")
    fuzzy.action = #selector(fuzzyChanged)
    fuzzy.setAccessibilityLabel("模糊搜索")
    fuzzy.toolTip = "按顺序匹配文件名，例如「海记」可找到「海岸笔记」（⌥⌘F）"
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
    brandGroup.alignment = .centerY
    brandGroup.spacing = 0
    brandGroup.detachesHiddenViews = false
    NSLayoutConstraint.activate([
      brand.widthAnchor.constraint(equalToConstant: 36), brand.heightAnchor.constraint(equalToConstant: 36),
      accessWarning.widthAnchor.constraint(equalToConstant: 22), accessWarning.heightAnchor.constraint(equalToConstant: 26)
    ])
    accessObservation = accessReminder.$needsAttention.sink { [weak self] needed in
      self?.accessWarning.isHidden = !needed
    }
    let toolbar = NSStackView(views: [brandGroup, field, folders, fuzzy])
    toolbar.alignment = .centerY
    toolbar.distribution = .fill
    toolbar.spacing = 10
    toolbar.setCustomSpacing(6, after: folders)
    let header = NSVisualEffectView()
    header.material = .headerView
    header.blendingMode = .behindWindow
    header.state = .followsWindowActiveState
    toolbar.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(toolbar)
    NSLayoutConstraint.activate([
      toolbar.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 14),
      toolbar.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14),
      toolbar.topAnchor.constraint(equalTo: header.topAnchor, constant: 11),
      toolbar.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -11)
    ])
    for (key, title, minimum, width) in [("Name", "名称", 124.0, 245.0), ("Path", "位置", 104, 257),
      ("Size", "大小", 64, 88), ("Modified", "修改日期", 88, 145)]
    {
      let column = NSTableColumn(identifier: .init(key))
      column.title = title
      column.headerCell.font = BrandType.native(12, .medium)
      column.minWidth = minimum
      column.width = width
      table.addTableColumn(column)
    }
    table.style = .inset
    table.intercellSpacing.width = 10
    table.rowHeight = 30
    table.usesAutomaticRowHeights = false
    table.allowsMultipleSelection = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.setAccessibilityLabel("搜索结果")
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(openClicked)
    table.focusSearch = { [weak self] in self?.focusSearch() }
    table.fileAction = { [weak self] in self?.perform($0) }
    table.setDraggingSourceOperationMask(.copy, forLocal: false)
    table.canDrag = { [weak self] in self?.canDrag($0, at: $1) ?? false }
    actions.report = { [weak self] in self?.status.stringValue = $0 }
    actions.preview.table = table
    actions.preview.navigate = { [weak self] direction in
      guard let self else { return }
      let next = self.table.selectedRow + (direction == "down" ? 1 : -1)
      guard (0..<self.total).contains(next) else { return }
      self.table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
      self.table.scrollRowToVisible(next)
    }
    let responder = PreviewResponder(preview: actions.preview)
    responder.nextResponder = window.nextResponder
    window.nextResponder = responder
    previewResponder = responder
    let menu = NSMenu()
    menu.delegate = self
    for group in ClassicFileActions.groups {
      if !menu.items.isEmpty { menu.addItem(.separator()) }
      for (title, action, symbol) in group {
        let item = menu.addItem(withTitle: title, action: #selector(contextCommand(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      }
    }
    table.menu = menu
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    privacy.target = self
    privacy.action = #selector(showPrivacy)
    privacy.bezelStyle = .rounded
    privacy.toolTip = "选择要加入本机索引的目录"
    status.lineBreakMode = .byTruncatingTail
    status.textColor = .secondaryLabelColor
    status.setAccessibilityLabel("搜索状态")
    retryScan.target = self
    retryScan.action = #selector(rescan)
    retryScan.isHidden = true
    let footer = NSStackView(views: [status, retryScan, privacy])
    footer.distribution = .fill
    footer.alignment = .centerY
    footer.edgeInsets = NSEdgeInsets(top: 7, left: 14, bottom: 7, right: 14)
    status.setContentHuggingPriority(.defaultLow, for: .horizontal)
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let separator = NSBox()
    separator.boxType = .separator
    let content = NSStackView(views: [header, scroll, separator, footer])
    content.orientation = .vertical
    content.alignment = .leading
    content.distribution = .fill
    content.spacing = 0
    for view in [header, scroll, separator, footer] {
      view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    }
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    window.contentView = content
    window.initialFirstResponder = field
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
        if selector == #selector(toggleFuzzy) { item.keyEquivalentModifierMask = [.command, .option] }
        if selector == #selector(NSApplication.terminate(_:)) || selector == #selector(NSApplication.hide(_:)) {
          item.target = NSApp
        } else if title != "编辑" && title != "窗口" && selector != #selector(NSWindow.performClose(_:)) {
          item.target = self
        }
      }
    }
    addMenu("Everything", [("隐藏 Everything", #selector(NSApplication.hide(_:)), "h"),
      ("退出 Everything", #selector(NSApplication.terminate(_:)), "q")])
    addMenu("文件", [("打开", #selector(openSelected), "o"), ("在访达中显示", #selector(revealSelected), "r"),
      ("显示简介", #selector(showInfo), "i"), ("拷贝路径", #selector(copyPath), ""), ("打开索引或 EFU…", #selector(chooseIndex), "O"),
      ("返回本机索引", #selector(openLocalIndex), ""), ("重新扫描", #selector(rescan), ""),
      ("关闭窗口", #selector(NSWindow.performClose(_:)), "w")])
    addMenu("编辑", [("剪切", #selector(NSText.cut(_:)), "x"), ("拷贝", #selector(NSText.copy(_:)), "c"),
      ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")])
    addMenu("搜索", [("定位搜索框", #selector(focusSearch), "f"),
      ("模糊搜索", #selector(toggleFuzzy), "f"), ("默认使用模糊搜索", #selector(toggleDefaultFuzzy), ""),
      ("切换文件夹筛选", #selector(toggleFolders), ""), ("按相关性排序", #selector(toggleRelevance), "")])
    addMenu("窗口", [("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
      ("缩放", #selector(NSWindow.performZoom(_:)), "")])
    addMenu("帮助", [("完全磁盘访问指南…", #selector(showAccessReminder), "")])
    NSApp.mainMenu = menu
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(rescan) { return !busy && checkOutput == nil }
    if menuItem.action == #selector(chooseIndex) || menuItem.action == #selector(openLocalIndex) { return !busy }
    if menuItem.action == #selector(toggleFuzzy) { menuItem.state = fuzzy.state }
    if menuItem.action == #selector(toggleDefaultFuzzy) {
      menuItem.state = preferences["defaultFuzzy"] as? Bool == true ? .on : .off
      return preferencesWritable
    }
    if menuItem.action == #selector(toggleRelevance) { menuItem.state = relevanceSorting ? .on : .off }
    if menuItem.action == #selector(toggleFolders) { menuItem.state = folders.state }
    if let action = menuItem.representedObject as? String { return allows(action) }
    if menuItem.action == #selector(openSelected) { return !offlineCatalog && current && total > 0 }
    if menuItem.action == #selector(revealSelected) { return allows("reveal") }
    if menuItem.action == #selector(showInfo) { return allows("info") }
    if menuItem.action == #selector(copyPath) { return allows("paths") }
    return true
  }

  func menuWillOpen(_ menu: NSMenu) { contextEpoch = selectionEpoch }

  @objc private func contextCommand(_ sender: NSMenuItem) {
    guard contextEpoch == selectionEpoch, let action = sender.representedObject as? String else { return }
    perform(action)
  }

  private func showWindow() {
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    focusSearch()
  }

  @objc private func focusSearch() {
    if let editor = field.currentEditor() as? NSTextView {
      if !editor.hasMarkedText() { editor.selectAll(nil) }
    } else {
      window.makeFirstResponder(field)
    }
  }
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
  private func updateSearchPrompt() {
    field.placeholderString = fuzzy.state == .on ? "模糊搜索文件名…" : "搜索文件名、路径或表达式…"
  }
  @objc private func fuzzyChanged() {
    updateSearchPrompt()
    if !field.stringValue.isEmpty || !current { submit() }
  }
  @objc private func toggleFuzzy() {
    fuzzy.state = fuzzy.state == .on ? .off : .on
    fuzzyChanged()
  }
  @objc private func toggleDefaultFuzzy() {
    let previous = preferences["defaultFuzzy"]
    preferences["defaultFuzzy"] = previous as? Bool != true
    if !savePreferences() { preferences["defaultFuzzy"] = previous }
  }
  @objc private func toggleRelevance() {
    let enabled = !relevanceSorting
    saveSort(enabled ? SavedSearchSort.relevance : "", ascending: !enabled)
  }

  func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
    guard let key = SavedSearchSort.columns[tableColumn.identifier.rawValue] else { return }
    if sortKey != key { saveSort(key, ascending: true) }
    else if preferences["sortAscending"] as? Bool != false { saveSort(key, ascending: false) }
    else { saveSort("", ascending: true) }
  }

  private func saveSort(_ key: String, ascending: Bool) {
    preferences["sortKey"] = key
    preferences["sortAscending"] = ascending
    _ = savePreferences()
    submit(background: true)
  }

  private func savePreferences() -> Bool {
    if checkOutput == nil && preferencesWritable {
      do {
        try JSONSerialization.data(withJSONObject: preferences, options: [.prettyPrinted, .sortedKeys])
          .write(to: AppProfile.preferences, options: .atomic)
      } catch {
        status.stringValue = error.localizedDescription
        return false
      }
    }
    return preferencesWritable
  }

  @objc private func showPrivacy() {
    guard !waitingForGrant, !busy else { return }
    let panel = NSAlert()
    panel.messageText = "本地搜索范围"
    panel.informativeText = "选择要加入本机索引的目录。可搜索普通文件，仍跳过照片图库、音乐资料库等应用私有内容。"
    let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 180, height: 28))
    let choices = PersonalFolder.allCases
    menu.addItems(withTitles: choices.map(\.title))
    menu.setAccessibilityLabel("选择要加入索引的目录")
    panel.accessoryView = menu
    panel.addButton(withTitle: "授权所选目录…")
    panel.addButton(withTitle: "关闭").keyEquivalent = "\u{1b}"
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
    guard current, !readOnly, !busy, !polling else { return }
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
        if (reply.changed == true || reply.metadata_changed == true || reply.scope_published == true || (wasUpdating && !self.scopeUpdating)),
          self.searchWork == nil, self.displayed == self.generation { self.submit(background: true) }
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
    guard !textView.hasMarkedText() else { return false }
    if selector == #selector(NSResponder.insertNewline(_:)) {
      openSelected()
      return true
    }
    guard selector == #selector(NSResponder.moveDown(_:)), current, total > 0 else { return false }
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    table.scrollRowToVisible(0)
    window.makeFirstResponder(table)
    return true
  }

  private func submit(background: Bool = false) {
    searchWork?.cancel()
    searchWork = nil
    guard ready && !quitting else { return }
    generation &+= 1
    let ticket = generation
    let key = sortKey
    let epoch = selectionEpoch
    let ascending = preferences["sortAscending"] as? Bool != false
    let sortState = "\(key):\(ascending)"
    if indicatedSort != sortState {
      indicatedSort = sortState
      for column in table.tableColumns {
        let selected = SavedSearchSort.columns[column.identifier.rawValue] == key
        table.setIndicatorImage(selected ? NSImage(named: ascending
          ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: column)
      }
    }
    let sort = jsonString(["key": key.isEmpty ? "automatic" : key,
      "direction": key == SavedSearchSort.relevance || preferences["sortAscending"] as? Bool == false ? "desc" : "asc"])
    engine.search(query: field.stringValue, directory: "", sensitive: false, generation: ticket,
      sort: sort, flags: fuzzy.state == .on ? SearchState.fuzzy : 0,
      category: folders.state == .on ? "folder:" : "", omitted: hidden) { [weak self] result in
      guard let self, !self.quitting, ticket == self.generation else { return }
      switch result {
      case .success(let (reply, rows)) where reply.status == "ok":
        if background, epoch == self.selectionEpoch, self.confirmedEpoch == epoch,
          !self.table.selectedRowIndexes.isEmpty
        {
          self.engine.perform({ try decode(cn_selected($0, ticket, false)) }) { [weak self] saved in
            guard let self, ticket == self.generation, !self.quitting else { return }
            var restored = IndexSet()
            if self.selectionEpoch == epoch, case .success(let reply) = saved, reply.status == "ok" {
              for bounds in reply.ranges ?? [] where bounds.count == 2 {
                restored.insert(integersIn: bounds[0]..<bounds[1])
              }
            }
            self.present(reply, rows: rows, ticket: ticket, background: true, restored: restored)
          }
        } else {
          self.present(reply, rows: rows, ticket: ticket, background: background, restored: [])
        }
      case .failure(let error):
        self.status.stringValue = error.localizedDescription
        self.finishCheck(error: error.localizedDescription)
      default: break
      }
    }
  }

  private func present(_ reply: Reply, rows: [Row], ticket: UInt64, background: Bool, restored: IndexSet) {
    metadataQueue.cancelAllOperations()
    fetchingMetadata.removeAll()
    replacingRows = true
    selectionEpoch &+= 1
    confirmedEpoch = restored.isEmpty ? nil : selectionEpoch
    displayed = ticket
    highlights = reply.highlights ?? []
    fuzzyHighlights = FuzzyHighlights(terms: reply.fuzzy_terms ?? [])
    pages = [0: rows]
    pending = []
    total = reply.total ?? 0
    table.deselectAll(nil)
    table.reloadData()
    if !restored.isEmpty { table.selectRowIndexes(restored, byExtendingSelection: false) }
    replacingRows = false
    if !background && total > 0 { table.scrollRowToVisible(0) }
    if actions.preview.isVisible {
      if restored.isEmpty { actions.preview.hide() } else { updatePreview() }
    }
    updateStatus()
    if checkOutput != nil { checkTable() }
  }

  private func updateStatus() {
    let selected = table.numberOfSelectedRows
    if total == 0 && (busy || scopeUpdating) { status.stringValue = "正在更新索引" }
    else { status.stringValue = (selected > 0 ? "已选 \(selected.formatted()) 项 · " : "") + "\(total.formatted()) 个结果" }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { total }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column else { return nil }
    let key = column.identifier.rawValue
    let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? ResultCell
      ?? makeCell(column.identifier)
    guard let label = cell.textField else { return cell }
    guard let entry = rowAt(row) else {
      if key == "Modified" { cell.setDate(nil, formatter: dates) }
      label.stringValue = ""
      label.toolTip = nil
      cell.awaitingIcon = false
      cell.imageView?.image = nil
      loadPage(row / 128 * 128)
      return cell
    }
    switch key {
    case "Name":
      cell.setText(label, DisplayPath.name(entry.path, offline: offlineCatalog),
        highlights: highlights, sensitive: false, fuzzy: fuzzyHighlights)
      label.toolTip = entry.path
      setIcon(entry, on: cell)
    case "Path":
      let parent = DisplayPath.parent(entry.path, offline: offlineCatalog)
      cell.setText(label, DisplayPath.readable(parent, root: "/", offline: offlineCatalog),
        highlights: highlights, sensitive: false)
      label.toolTip = parent
    default:
      setMetadata(entry, column: key, cell: cell)
      if !entry.metadata_loaded && !offlineCatalog { fetchMetadata(entry) }
    }
    return cell
  }

  private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> ResultCell {
    let cell = ResultCell()
    cell.identifier = id
    let name = id.rawValue == "Name"
    let label = NSTextField(labelWithString: "")
    label.lineBreakMode = .byTruncatingMiddle
    label.maximumNumberOfLines = 1
    label.cell?.usesSingleLineMode = true
    label.cell?.wraps = false
    if !name { label.textColor = .secondaryLabelColor }
    if !name && id.rawValue != "Path" { label.alignment = .right }
    cell.addSubview(label)
    cell.textField = label
    cell.setLabelFont(BrandType.native(name ? 14 : 13))
    if name {
      let image = NSImageView()
      image.setAccessibilityElement(false)
      cell.addSubview(image)
      cell.imageView = image
    }
    return cell
  }

  private func setIcon(_ row: Row, on cell: ResultCell) {
    let image = icons.image(row, offline: offlineCatalog) { [weak self] in
      self?.refreshPendingIcons()
    }
    cell.awaitingIcon = image == nil
    cell.imageView?.image = image ?? (row.is_directory ? FileIcons.folderPlaceholder : FileIcons.filePlaceholder)
  }

  // IconServices may finish several types together or after a new query.
  // Inspect only pending visible cells, with the current page and identity.
  private func refreshPendingIcons() {
    guard !iconRefreshQueued else { return }
    iconRefreshQueued = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.iconRefreshQueued = false
      guard self.current else { return }
      let column = self.table.column(withIdentifier: .init("Name"))
      guard column >= 0 else { return }
      self.table.enumerateAvailableRowViews { _, index in
        if let cell = self.table.view(atColumn: column, row: index, makeIfNecessary: false) as? ResultCell,
          cell.awaitingIcon, let item = self.rowAt(index), cell.representedPath == item.path {
          self.setIcon(item, on: cell)
        }
      }
    }
  }

  private func setMetadata(_ entry: Row, column: String, cell: ResultCell) {
    if column == "Size" {
      cell.textField?.stringValue = entry.is_directory ? "—" : (entry.size.map(sizes.string(fromByteCount:)) ?? "—")
    } else {
      cell.setDate(entry.modified, formatter: dates)
    }
  }

  private func fetchMetadata(_ row: Row) {
    let index = row.index, ticket = displayed
    guard fetchingMetadata[index] == nil, current else { return }
    if fetchingMetadata.count > 64 {
      let range = table.rows(in: table.visibleRect)
      for (key, work) in fetchingMetadata where !NSLocationInRange(key, range) {
        work.cancel()
        fetchingMetadata.removeValue(forKey: key)
      }
    }
    let operation = RowMetadataOperation(row: row) { [weak self] work, result in
      guard let self, self.fetchingMetadata[index] === work else { return }
      self.fetchingMetadata.removeValue(forKey: index)
      guard self.current, self.displayed == ticket, self.rowAt(index)?.path == row.path else { return }
      self.pages[index / 128 * 128]?[index % 128] = result
      for key in ["Size", "Modified"] {
        let column = self.table.column(withIdentifier: .init(key))
        if column >= 0, let cell = self.table.view(atColumn: column, row: index, makeIfNecessary: false) as? ResultCell {
          self.setMetadata(result, column: key, cell: cell)
        }
      }
    }
    fetchingMetadata[index] = operation
    metadataQueue.addOperation(operation)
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

  private var current: Bool { ready && !quitting && displayed == generation }

  private func allows(_ action: String) -> Bool {
    current && ClassicFileActions.allows(action, count: table.numberOfSelectedRows, offline: offlineCatalog)
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !replacingRows else { return }
    selectionEpoch &+= 1
    confirmedEpoch = nil
    guard current else { return }
    updateStatus()
    let indices = table.selectedRowIndexes
    let epoch = selectionEpoch, ticket = displayed
    let ranges = indices.rangeView.map { [$0.lowerBound, $0.upperBound] }
    let cached = indices.count <= 1024 ? indices.compactMap { rowAt($0)?.path } : []
    let fallback = cached.count == indices.count ? jsonString(cached) : "null"
    engine.perform({ try decode(cn_select($0, ticket, jsonString(ranges), fallback)) }) { [weak self] result in
      guard let self, self.current, self.displayed == ticket, self.selectionEpoch == epoch else { return }
      guard case .success(let reply) = result, reply.status == "ok", reply.selection_count == indices.count else {
        self.status.stringValue = "索引已更新，请重新选择文件。"
        return
      }
      self.confirmedEpoch = epoch
      if self.actions.preview.isVisible {
        if !self.offlineCatalog, let paths = reply.paths, paths.count == indices.count {
          self.actions.preview.update(paths)
        } else {
          self.updatePreview()
        }
      }
    }
  }

  // The serial engine resolves a click before its command. Reject partial matches,
  // a new selection, and delayed replies from a previous index or query.
  private func resolve(limit: Int = 0, top: Bool = false, _ completion: @escaping ([String]) -> Void) {
    guard current, table.numberOfSelectedRows > 0 else { return }
    let epoch = selectionEpoch, ticket = displayed, count = table.numberOfSelectedRows
    engine.perform({ handle in
      try decode(top ? cn_selection_top_paths(handle, 0) : cn_selection_paths(handle, limit))
    }) { [weak self] result in
      guard let self, self.current, self.displayed == ticket, self.selectionEpoch == epoch else { return }
      guard self.confirmedEpoch == epoch, case .success(let reply) = result,
        reply.status == "ok", let paths = reply.paths, !paths.isEmpty,
        top || paths.count == (limit > 0 ? min(limit, count) : count)
      else {
        self.status.stringValue = "无法定位全部选中项目，请重新选择。"
        return
      }
      completion(paths)
    }
  }

  private func updatePreview() {
    if !allows("preview") { actions.preview.hide(); return }
    resolve(limit: PreviewController.limit) { [weak self] in self?.actions.preview.update($0) }
  }

  private func perform(_ action: String) {
    if action == "preview", actions.preview.isVisible { actions.preview.hide(); return }
    guard allows(action) else { return }
    if table.numberOfSelectedRows > 4096 && action != "preview" {
      status.stringValue = "一次可处理 4,096 个项目，请分批操作。"
      return
    }
    let epoch = selectionEpoch
    let top = ["copyTo", "moveTo", "trash"].contains(action)
    resolve(limit: action == "preview" ? PreviewController.limit : 0, top: top) { [weak self] paths in
      guard let self else { return }
      let terminal = (self.preferences["terminal"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      self.actions.perform(action, paths: paths, offline: self.offlineCatalog, terminal: terminal) { [weak self] commit in
        guard let self, self.current, self.selectionEpoch == epoch else { return }
        self.resolve(top: top) { latest in
          guard paths == latest else { self.status.stringValue = "文件已变化，请重新选择。"; return }
          commit()
        }
      }
    }
  }

  @objc private func openClicked() {
    if table.clickedRow >= 0, table.selectedRowIndexes.contains(table.clickedRow) { perform("open") }
  }
  @objc private func openSelected() {
    guard current, !offlineCatalog, total > 0 else { return }
    if table.selectedRow < 0 { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    perform("open")
  }
  @objc private func revealSelected() { perform("reveal") }
  @objc private func copyPath() { perform("paths") }
  @objc private func showInfo() { perform("info") }

  private func canDrag(_ indices: IndexSet, at origin: NSPoint) -> Bool {
    guard current, !offlineCatalog, !indices.isEmpty, indices.count <= 4096 else { return false }
    if indices.allSatisfy({ rowAt($0) != nil }) { return true }
    // A multi-selection can span evicted pages. Resolve it as one unit so
    // AppKit never silently drops the rows that are no longer on screen.
    guard let event = NSApp.currentEvent, indices == table.selectedRowIndexes else { return false }
    resolve { [weak self] paths in
      guard let self, NSEvent.pressedMouseButtons & 1 != 0 else { return }
      let items = paths.map { path -> NSDraggingItem in
        let item = NSDraggingItem(pasteboardWriter: fileURL(path) as NSURL)
        item.setDraggingFrame(NSRect(origin: origin, size: NSSize(width: 24, height: 24)),
          contents: FileIcons.filePlaceholder)
        return item
      }
      self.table.beginDraggingSession(with: items, event: event, source: self)
    }
    return false
  }

  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
    -> NSDragOperation { .copy }

  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
    guard current, !offlineCatalog, let item = rowAt(row) else { return nil }
    return URL(fileURLWithPath: item.path, isDirectory: item.is_directory) as NSURL
  }

  private func checkCompactControls() -> Bool {
    guard let content = window.contentView else {
      finishCheck(error: "Missing AppKit content view")
      return false
    }
    // Exercise the widest header at the minimum window width without probing permissions.
    accessWarning.isHidden = false
    window.setContentSize(NSSize(width: window.minSize.width, height: 320))
    content.layoutSubtreeIfNeeded()
    func rect(_ view: NSView) -> NSRect {
      let frame = view.alignmentRect(forFrame: view.frame)
      return content.convert(frame, from: view.superview)
    }
    let warning = rect(accessWarning), search = rect(field), folder = rect(folders), match = rect(fuzzy)
    guard content.bounds.width <= window.minSize.width + 1,
      [warning, search, folder, match].allSatisfy({ content.bounds.contains($0) }),
      search.width >= 116, search.height >= 20, folder.width >= 44, match.width >= 54,
      !warning.intersects(search), !search.intersects(folder), !folder.intersects(match),
      abs(folder.midY - search.midY) <= 1, abs(match.midY - search.midY) <= 1,
      folders.state == .on, fuzzy.state == .off, privacy.isEnabled else {
      finishCheck(error: "Compact controls: \(content.bounds), \(warning), \(search), \(folder), \(match)")
      return false
    }
    accessWarning.isHidden = true
    content.layoutSubtreeIfNeeded()
    guard rect(field) == search else {
      finishCheck(error: "Removing the permission badge displaced the search field")
      return false
    }
    accessWarning.isHidden = false
    content.layoutSubtreeIfNeeded()
    guard let editor = field.currentEditor() as? NSTextView,
      control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))),
      window.firstResponder === table, table.selectedRow == 0 else {
      finishCheck(error: "Search field did not hand keyboard focus to the first result")
      return false
    }
    return true
  }

  private func checkTable() {
    guard relevanceSorting, let first = rowAt(0), first.is_directory,
      DisplayPath.name(first.path, offline: offlineCatalog) == "Coding" else {
      finishCheck(error: "Incorrect initial folder order"); return
    }
    guard checkCompactControls() else { return }
    let indices = IndexSet(integersIn: 0..<min(2, total))
    table.selectRowIndexes(indices, byExtendingSelection: false)
    window.contentView?.layoutSubtreeIfNeeded()
    let frame = table.rect(ofRow: 0)
    guard let event = NSEvent.mouseEvent(with: .rightMouseDown,
      location: table.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil), modifierFlags: [],
      timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
      let menu = table.menu(for: event), table.selectedRowIndexes == indices,
      menu.items.contains(where: { $0.representedObject as? String == "paths" }),
      allows("paths"), allows("open") != offlineCatalog,
      table.canDragRows(with: indices, at: .zero) != offlineCatalog,
      (tableView(table, pasteboardWriterForRow: 0) != nil) != offlineCatalog
    else { finishCheck(error: "AppKit context menu, selection or drag guard failed"); return }
    guard let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultCell,
      let label = cell.textField else { finishCheck(error: "Missing selected cell"); return }
    cell.layoutSubtreeIfNeeded()
    guard label.frame.height > 0, abs(label.frame.midY - cell.bounds.midY) <= 0.5 else {
      finishCheck(error: "Selected text is off center"); return
    }
    let expected = indices.compactMap { rowAt($0)?.path }
    resolve { [weak self] paths in
      guard let self else { return }
      let board = NSPasteboard.withUniqueName()
      defer { board.releaseGlobally() }
      ClassicFileActions.write("paths", paths: paths, offline: self.offlineCatalog, to: board)
      guard paths == expected, board.string(forType: .string) == expected.joined(separator: "\n") else {
        self.finishCheck(error: "Copied paths do not match the selection"); return
      }
      if !self.offlineCatalog {
        ClassicFileActions.write("copy", paths: paths, offline: false, to: board)
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL]
        guard urls?.map(\.path) == expected else { self.finishCheck(error: "Invalid copied URLs"); return }
      }
      self.finishCheck(error: nil)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      self?.finishCheck(error: "Timed out resolving the AppKit selection")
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
  private var finishedCheck = false
  private func finishCheck(error: String?) {
    guard let checkOutput, !finishedCheck else { return }
    finishedCheck = true
    let data: [String: Any] = ["error": error as Any? ?? NSNull(), "rows": total, "version": ProcessInfo.processInfo.operatingSystemVersionString]
    try? JSONSerialization.data(withJSONObject: data).write(to: URL(fileURLWithPath: checkOutput))
    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in NSApp.terminate(nil) }
  }
}
