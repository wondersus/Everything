import AppKit
import CNative
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The AppKit window for macOS before SwiftUI Observation. Engine ownership,
/// cancellation, snapshots and profile paths are shared with the newer window.
final class ClassicApplication: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSWindowDelegate,
  NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation, NSDraggingSource, NSMenuDelegate
{
  private let engine = Engine()
  private let shortcutManager = ActivationShortcutManager()
  private var canRegisterShortcut: Bool {
    checkOutput == nil && AppProfile.argument("--index") == nil && AppProfile.argument("--profile") == nil
      && ProcessInfo.processInfo.environment["EVERYTHING_PROFILE"] == nil
      && ProcessInfo.processInfo.environment["WANXUN_PROFILE"] == nil
  }
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 610),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
  private let workspace = ClassicWorkspace(frame: NSRect(x: 0, y: 0, width: 1020, height: 610))
  private var field: QueryTextField { workspace.input.editor }
  private var status: NSTextField { workspace.status }
  private var privacy: NSButton { workspace.privacy }
  private var retryScan: NSButton { workspace.retry }
  private var folders: NSButton { workspace.folder }
  private var fuzzy: NSButton { workspace.fuzzy }
  private var accessWarning: NSButton { workspace.warning }
  private var collection: FileCollection = .all
  private var criteria = SearchState.initial(fuzzy: false)
  private var displayedSensitive = false
  private var root = "/"
  private var helpWindow: NSWindow?
  private var lastTime: Double?
  private var flags: UInt8 { criteria.flags ?? 0 }
  private var hasCriteria: Bool { criteria.sensitive || flags != 0 || !criteria.directory.isEmpty }
  private var canReset: Bool { hasCriteria || collection != .all || !criteria.query.isEmpty }
  private let table = ResultsView()
  private let actions = ClassicFileActions()
  private lazy var renderer = ResultRenderer(table: table) { [weak self] in self?.rowAt($0) }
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
  private let accessReminder = FullDiskAccessReminder()
  private var accessObservation: AnyCancellable?
  private var waitingForGrant = false { didSet { privacy.isEnabled = !busy && !waitingForGrant } }
  private var timer: Timer?
  private var lock: Int32 = -1
  private var quitting = false
  private var busy = false { didSet { privacy.isEnabled = !busy && !waitingForGrant } }
  private var scopeUpdating = false
  private enum IndexWarning: String {
    case rescan = "索引需要重新扫描"
    case stopped = "实时更新已停止"
  }
  private var indexWarning: IndexWarning?
  private var needsRescan: Bool { indexWarning == .rescan }
  private var localSearchAccess: LocalSearchAccess?
  private var configured = false
  private var pendingCatalog: String?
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
  private var refreshing = false
  private var refreshPending = false
  private var metadataRefreshPending = false
  private var visibleRowsStale = false
  private var lastSearch = 0.0
  private var pages = ResultPages()
  private var pageRevision: UInt64 = 0
  private var pending: Set<Int> = []
  private var viewportScheduled = false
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
    if checkOutput == nil { window.setFrameAutosaveName("EverythingClassicWindow") }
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
      showWindow()
      status.stringValue = error.localizedDescription
      return
    }
    // Launch Services can send a search URL before didFinishLaunching.
    criteria.flags = SearchState.initial(fuzzy: preferences["defaultFuzzy"] as? Bool == true).flags
    updateControls()
    applyDisplayPreferences()
    if canRegisterShortcut {
      shortcutManager.listen { [weak self] in
        guard let self, !self.quitting, self.window.attachedSheet == nil else { return }
        if self.window.isKeyWindow { self.window.orderOut(nil) } else { self.showWindow() }
      }
      do { try shortcutManager.apply(ActivationShortcut.configured(in: preferences)) }
      catch { workspace.display.toolTip = "全局快捷键已被占用，可在显示与搜索设置中重试" }
    }
    showWindow()
    let grants = checkOutput == nil ? PersonalFolderAccess.confirmedMask() : 0
    engine.configureLocalSearch(checkOutput == nil && (preferences["localSearchEnabled"] as? Bool ?? true), granted: grants) {
      [weak self] access in
      guard let self, !self.quitting else { return }
      self.localSearchAccess = access
      self.configured = true
      if self.openPendingCatalog() { return }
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
    if window.contentView === workspace { showWindow() }
    var searching = false
    for url in urls {
      if url.isFileURL, url.pathExtension.lowercased() == "efu" {
        pendingCatalog = url.path
      } else if url.scheme == "everything" || url.scheme == "wanxun",
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
          .first(where: { $0.name == "q" || $0.name == "query" })?.value {
        setQuery(query)
        searching = true
      }
    }
    guard configured, !openPendingCatalog() else { return }
    if searching { submit() }
  }

  @discardableResult private func openPendingCatalog() -> Bool {
    guard !busy, !quitting, let path = pendingCatalog else { return false }
    pendingCatalog = nil
    openIndex(path, readOnly: true)
    return true
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    quitting = true
    cancelPageWork()
    actions.preview.hide()
    timer?.invalidate()
    searchWork?.cancel()
    engine.close(save: ready && !readOnly && !needsRescan, discardOnFailure: confirmDiscardIndex) { [weak self] error in
      if let self, let error {
        self.quitting = false
        self.showWindow()
        self.busy = false
        self.startPolling()
        if self.current { self.resumeDisplay() }
        else { self.submit(background: self.refreshing) }
        self.status.stringValue = error.localizedDescription
      }
      sender.reply(toApplicationShouldTerminate: error == nil)
    }
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    try? shortcutManager.apply(nil)
    if lock >= 0 { Darwin.close(lock) }
  }

  @MainActor private func buildWindow() {
    window.title = AppProfile.displayName
    window.contentMinSize = NSSize(width: 480, height: 320)
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    field.delegate = self
    for (button, selector) in [
      (workspace.input.clear, #selector(clearQuery)), (folders, #selector(folderPressed)),
      (fuzzy, #selector(fuzzyChanged)), (workspace.options, #selector(showOptions(_:))),
      (workspace.title, #selector(showCategories(_:))), (workspace.display, #selector(showDisplay(_:))),
      (workspace.helpButton, #selector(showHelpWindow)), (workspace.emptyAction, #selector(emptyAction)),
      (accessWarning, #selector(showAccessReminder)), (privacy, #selector(showPrivacy)),
      (retryScan, #selector(rescan)),
    ] {
      button.target = self
      button.action = selector
    }
    workspace.sidebar.choose = { [weak self] item in
      guard let self else { return }
      self.selectCollection(item)
      if NSApp.currentEvent?.type == .leftMouseDown || NSApp.currentEvent?.type == .leftMouseUp {
        self.window.makeFirstResponder(self.field)
      }
    }
    accessObservation = accessReminder.$needsAttention.sink { [weak self] needed in
      self?.accessWarning.isHidden = !needed
    }
    for (key, title, minimum, width) in [("Name", "名称", 130.0, 258.0), ("Path", "位置", 102, 275),
      ("Size", "大小", 60, 88), ("Modified", "修改日期", 76, 145), ("Created", "创建日期", 76, 145)] {
      let column = NSTableColumn(identifier: .init(key))
      column.title = title
      column.headerCell.font = BrandType.native(12, .medium)
      column.minWidth = minimum
      column.width = width
      column.isHidden = key == "Created"
      table.addTableColumn(column)
    }
    table.style = .inset
    table.intercellSpacing.width = 10
    table.rowHeight = 32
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
    workspace.scroll.documentView = table
    let clip = workspace.scroll.contentView
    clip.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(scheduleViewport),
      name: NSView.boundsDidChangeNotification, object: clip)
    table.headerView?.menu = columnMenu()
    window.contentView = workspace
    window.initialFirstResponder = field
  }

  func windowDidBecomeKey(_ notification: Notification) {
    workspace.input.needsDisplay = true
    resumeDisplay()
  }
  func windowDidDeminiaturize(_ notification: Notification) { resumeDisplay() }
  func applicationDidUnhide(_ notification: Notification) { resumeDisplay() }
  private func resumeDisplay() {
    guard shown, current, !busy else { return }
    if refreshPending { submit(background: true) }
    else if visibleRowsStale { refreshMetadata() }
    else { scheduleViewport() }
  }
  func windowDidResignKey(_ notification: Notification) { workspace.input.needsDisplay = true }

  private func buildMenu() {
    let menu = NSMenu()
    func addMenu(_ title: String, target: AnyObject?, _ rows: [(String, Selector, String)]) {
      let header = NSMenuItem()
      header.submenu = NSMenu(title: title)
      menu.addItem(header)
      for (caption, selector, shortcut) in rows {
        let item = header.submenu!.addItem(withTitle: caption, action: selector, keyEquivalent: shortcut)
        if [#selector(toggleFuzzy), #selector(copyPath), #selector(rescan)].contains(selector) {
          item.keyEquivalentModifierMask = [.command, .option]
        }
        if selector != #selector(NSWindow.performClose(_:)) { item.target = target }
      }
    }
    addMenu(AppProfile.displayName, target: NSApp, [("隐藏 \(AppProfile.displayName)", #selector(NSApplication.hide(_:)), "h"),
      ("退出 \(AppProfile.displayName)", #selector(NSApplication.terminate(_:)), "q")])
    addMenu("文件", target: self, [("打开", #selector(openSelected), "o"), ("在访达中显示", #selector(revealSelected), "r"),
      ("快速查看", #selector(quickLook), "y"), ("显示简介", #selector(showInfo), "i"),
      ("拷贝路径", #selector(copyPath), "c"), ("打开索引或 EFU 清单…", #selector(chooseIndex), "O"),
      ("返回本机索引", #selector(openLocalIndex), ""), ("重新扫描", #selector(rescan), "r"),
      ("关闭窗口", #selector(NSWindow.performClose(_:)), "w")])
    addMenu("编辑", target: nil, [("撤销", NSSelectorFromString("undo:"), "z"),
      ("重做", NSSelectorFromString("redo:"), "Z"),
      ("剪切", #selector(NSText.cut(_:)), "x"), ("拷贝", #selector(NSText.copy(_:)), "c"),
      ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")])
    addMenu("搜索", target: self, [("定位搜索框", #selector(focusSearch), "f"),
      ("模糊搜索", #selector(toggleFuzzy), "f"), ("默认使用模糊搜索", #selector(toggleDefaultFuzzy), ""),
      ("切换文件夹筛选", #selector(toggleFolders), ""), ("按相关性排序", #selector(toggleRelevance), "")])
    addMenu("显示", target: self, [("显示与搜索设置…", #selector(displaySettings), ","),
      ("紧凑行距", #selector(toggleDensity), "")])
    addMenu("窗口", target: nil, [("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
      ("缩放", #selector(NSWindow.performZoom(_:)), "")])
    addMenu("帮助", target: self, [("搜索语法与快捷键", #selector(showHelpWindow), "/"),
      ("完全磁盘访问指南…", #selector(showAccessReminder), "")])
    NSApp.mainMenu = menu
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if let column = menuItem.representedObject as? NSTableColumn {
      menuItem.state = column.isHidden ? .off : .on
      return preferencesWritable
    }
    if menuItem.action == #selector(rescan) { return !busy && !readOnly && checkOutput == nil }
    if menuItem.action == #selector(chooseIndex) || menuItem.action == #selector(openLocalIndex) { return !busy }
    if menuItem.action == #selector(showPrivacy) { return !busy && !waitingForGrant }
    if menuItem.action == #selector(selectAppearance(_:)) || menuItem.action == #selector(toggleOpaque) {
      return preferencesWritable
    }
    if menuItem.action == #selector(toggleDensity) {
      menuItem.state = table.rowHeight < 30 ? .on : .off
      return preferencesWritable
    }
    if menuItem.action == #selector(toggleFuzzy) { menuItem.state = fuzzy.state }
    if menuItem.action == #selector(toggleDefaultFuzzy) {
      menuItem.state = preferences["defaultFuzzy"] as? Bool == true ? .on : .off
      return preferencesWritable
    }
    if menuItem.action == #selector(toggleRelevance) { menuItem.state = relevanceSorting ? .on : .off }
    if menuItem.action == #selector(toggleFolders) { menuItem.state = folders.state }
    if menuItem.action == #selector(contextCommand(_:)), let action = menuItem.representedObject as? String { return allows(action) }
    // File shortcuts must not take over editing or act on a background selection.
    let resultsFocused = window.isKeyWindow && window.firstResponder === table
    if menuItem.action == #selector(openSelected) { return resultsFocused && allows("open") }
    if menuItem.action == #selector(revealSelected) { return resultsFocused && allows("reveal") }
    if menuItem.action == #selector(quickLook) { return actions.preview.active || (resultsFocused && allows("preview")) }
    if menuItem.action == #selector(showInfo) { return resultsFocused && allows("info") }
    if menuItem.action == #selector(copyPath) { return resultsFocused && allows("paths") }
    return true
  }

  func menuWillOpen(_ menu: NSMenu) { contextEpoch = selectionEpoch }

  @objc private func contextCommand(_ sender: NSMenuItem) {
    guard contextEpoch == selectionEpoch, let action = sender.representedObject as? String else { return }
    perform(action)
  }

  private func showWindow() {
    NSApp.activate(ignoringOtherApps: true)
    focusSearch()
  }

  @objc private func focusSearch() {
    if window.isMiniaturized { window.deminiaturize(nil) }
    if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
    guard window.attachedSheet == nil else { return }
    if field.currentEditor() == nil { window.makeFirstResponder(field) }
    if let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() {
      editor.selectAll(nil)
    }
  }
  @MainActor @objc private func showAccessReminder() {
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    accessReminder.present()
  }
  private func setQuery(_ text: String) {
    criteria.query = text
    field.stringValue = text
    workspace.input.updateAccessories(hasText: !text.isEmpty)
  }

  private func updateControls() {
    workspace.sidebar.select(collection)
    workspace.title.title = collection.title
    folders.state = collection == .folders ? .on : .off
    fuzzy.state = flags & SearchState.fuzzy == 0 ? .off : .on
    let filtering = criteria.sensitive || flags & ~SearchState.fuzzy != 0 || !criteria.directory.isEmpty
    workspace.options.state = filtering ? .on : .off
    var conditions = criteria.sensitive ? ["区分大小写"] : []
    for (label, bit) in Self.matchOptions where flags & bit != 0 { conditions.append(label) }
    if !criteria.directory.isEmpty { conditions.append(criteria.directory) }
    let description = conditions.joined(separator: " · ")
    workspace.options.toolTip = filtering ? description : "匹配选项"
    workspace.options.setAccessibilityValue(filtering ? description : "未限定")
    workspace.source.stringValue = filtering ? description : (offlineCatalog ? "离线清单" : (readOnly ? "索引快照" : "这台 Mac"))
    workspace.source.toolTip = workspace.source.stringValue
    for button in [folders, fuzzy, workspace.options] {
      button.contentTintColor = button.state == .on ? .white : .labelColor
    }
    let prompt = fuzzy.state == .on ? "模糊搜索文件名…" : "搜索文件名、路径或表达式…"
    workspace.input.prompt.stringValue = prompt
    field.setAccessibilityPlaceholderValue(prompt)
  }

  private func selectCollection(_ item: FileCollection) {
    guard item != collection else { return }
    collection = item
    updateControls()
    submit()
  }
  @objc private func folderPressed() { selectCollection(folders.state == .on ? .folders : .all) }
  @objc private func toggleFolders() { selectCollection(collection == .folders ? .all : .folders) }
  @objc private func clearQuery() {
    setQuery("")
    submit()
    window.makeFirstResponder(field)
  }
  @objc private func resetSearch() {
    criteria = .initial(fuzzy: false)
    collection = .all
    updateControls()
    clearQuery()
  }
  @objc private func fuzzyChanged() { setFlag(SearchState.fuzzy, enabled: fuzzy.state == .on) }
  @objc private func toggleFuzzy() { setFlag(SearchState.fuzzy, enabled: fuzzy.state != .on) }
  private func setFlag(_ bit: UInt8, enabled: Bool) {
    let previous = flags
    criteria.flags = SearchState.setting(bit, enabled: enabled, in: previous)
    updateControls()
    if !criteria.query.isEmpty || !current || (previous & ~SearchState.fuzzy) != (flags & ~SearchState.fuzzy) {
      submit()
    } else { updateEmpty() }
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
    if let folder = requestedFolder, let index = choices.firstIndex(of: folder) {
      menu.selectItem(at: index)
    }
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
    workspace.showEmpty(nil)
    busy = true
    retryScan.isHidden = true
    if !ready { status.stringValue = "正在打开索引，可先输入文件名或路径…" }
    engine.open(path, keepCurrent: ready, saveCurrent: ready && !self.readOnly && !needsRescan, updatePersonalScope: !readOnly,
      activatingFolder: activatingFolder) { [weak self] result in
      guard let self, !self.quitting else { return }
      self.busy = false
      defer { self.openPendingCatalog() }
      switch result {
      case .success(let reply):
        if let folder = activatingFolder, let access = self.localSearchAccess {
          var folders = access.folders
          folders[folder.key] = .available
          self.localSearchAccess = LocalSearchAccess(mode: .available, folders: folders)
        }
        self.offlineCatalog = (path as NSString).pathExtension.lowercased() == "efu"
        self.accept(reply, readOnly: readOnly)
        if reply.privacy_expanded == true && !readOnly && self.pendingCatalog == nil { self.rescan() }
      case .failure(let error):
        if activatingFolder != nil, !self.ready, case OpenIndexError.open = error {
          self.rescan()
          return
        }
        if self.ready, !self.current { self.submit(background: self.refreshing) }
        self.updateEmpty()
        self.status.stringValue = error.localizedDescription
        self.finishCheck(error: error.localizedDescription)
      }
    }
  }

  @objc private func rescan() {
    guard !busy, checkOutput == nil else { return }
    workspace.showEmpty(nil)
    busy = true
    retryScan.isHidden = true
    showScanProgress(0)
    let root = preferences["root"] as? String ?? "/"
    engine.scan(root: root, ignores: lines("ignores"), includes: lines("includes"), patterns: lines("patterns"),
      progress: { [weak self] count in self?.showScanProgress(count) }) {
      [weak self] result in
      guard let self, !self.quitting else { return }
      self.busy = false
      defer {
        self.updateEmpty()
        self.openPendingCatalog()
      }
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
    root = reply.root ?? "/"
    updateControls()
    scopeUpdating = reply.scope_updating == true
    indexWarning = nil
    ready = true
    startPolling()
    if !readOnly {
      engine.perform({ handle in
        _ = try decode(cn_watch(handle, true, AppProfile.index))
        return try decode(cn_checkpoint(handle, false))
      }) { [weak self] result in
        if case .failure(let error) = result { self?.status.stringValue = error.localizedDescription }
      }
    }
    if checkOutput != nil {
      setQuery("coding")
      collection = .folders
      updateControls()
    }
    submit()
  }

  private func startPolling() {
    timer?.invalidate()
    guard ready, !readOnly else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in self?.poll() }
    timer?.tolerance = 0.1
  }

  private func poll() {
    guard current, !readOnly, !busy, !polling else { return }
    polling = true
    let viewport = shown && window.occlusionState.contains(.visible) && total > 0
      ? table.rows(in: table.visibleRect) : nil
    engine.poll(generation: displayed, visible: viewport) { [weak self] result in
      guard let self else { return }
      self.polling = false
      guard !self.busy, !self.quitting, !self.readOnly else { return }
      switch result {
      case .failure(let error): self.status.stringValue = error.localizedDescription
      case .success(let reply): self.applyChanges(reply)
      }
    }
  }

  private func applyChanges(_ reply: Reply) {
    let wasUpdating = scopeUpdating
    scopeUpdating = reply.scope_updating == true
    let scopeChanged = reply.scope_published == true || (wasUpdating && !scopeUpdating)
    // Disconnection is reported once. Keep its recovery action available even
    // after a later poll or a selection change updates the status text.
    let previousWarning = indexWarning
    if reply.needs_rescan == true { indexWarning = .rescan }
    else if reply.watcher_stopped == true, !needsRescan { indexWarning = .stopped }
    if needsRescan && wasUpdating { rescan(); return }
    if indexWarning != previousWarning {
      updateStatus()
      updateEmpty()
    }
    let walking = reply.walking == true || scopeUpdating
    if walking {
      let delay = reply.applying == true ? 5 : 50
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in self?.poll() }
    } else if !shown {
      timer?.fireDate = Date(timeIntervalSinceNow: 2)
    }
    // A newer foreground request queued behind this poll already sees its changes.
    guard current else { return }
    let elapsed = ProcessInfo.processInfo.systemUptime - lastSearch
    if reply.changed == true || scopeChanged { refreshPending = true }
    if reply.metadata_changed == true {
      visibleRowsStale = true
      if SearchState.dependsOnMetadata(query: criteria.query, directory: criteria.directory,
        collection: collection, sortKey: sortKey) { metadataRefreshPending = true }
    }
    if metadataRefreshPending && SearchState.refreshDue(after: elapsed, backfilling: reply.metadata_indexing == true) {
      refreshPending = true
    }
    guard shown else { return }
    if refreshPending {
      if !walking || scopeChanged || SearchState.refreshDue(after: elapsed) { submit(background: true) }
    } else if visibleRowsStale {
      refreshMetadata()
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    guard !field.isComposing, criteria.query != field.stringValue else { return }
    criteria.query = field.stringValue
    refreshing = false
    guard ready, !quitting else { return }
    let delay = preferences["debounce"] as? Int ?? 0
    // Creating the new request cancels its predecessor. Only an actual debounce
    // needs to invalidate the old result before the replacement can be sent.
    guard [35, 100, 300].contains(delay) else { submit(); return }
    if actions.preview.requested { actions.preview.hide() }
    workspace.showEmpty(nil)
    generation &+= 1
    cn_cancel()
    searchWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.submit() }
    searchWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: work)
  }

  func controlTextDidEndEditing(_ notification: Notification) {
    workspace.input.updateAccessories(hasText: !field.stringValue.isEmpty)
    workspace.input.needsDisplay = true
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard !textView.hasMarkedText() else { return false }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      if !criteria.query.isEmpty { clearQuery() }
      else if canReset { resetSearch() }
      else { window.orderOut(nil) }
      return true
    }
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
    let preserve = background && (current || refreshing)
    let visible = table.rows(in: table.visibleRect)
    let firstRow = preserve && visible.location < total ? ResultPages.start(visible.location) : 0
    refreshing = preserve
    refreshPending = false
    metadataRefreshPending = false
    visibleRowsStale = false
    lastSearch = ProcessInfo.processInfo.systemUptime
    generation &+= 1
    let ticket = generation
    let key = sortKey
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
    if !preserve {
      if actions.preview.requested { actions.preview.hide() }
      workspace.showEmpty(nil)
    }
    engine.search(query: criteria.query, directory: criteria.directory, sensitive: criteria.sensitive, generation: ticket,
      firstRow: firstRow, sort: sort, flags: flags, category: collection.query, omitted: hidden) { [weak self] result in
      guard let self, !self.quitting, ticket == self.generation else { return }
      switch result {
      case .success(let (reply, rows)) where reply.status == "ok":
        self.finishSearch(reply, rows: rows, ticket: ticket)
      case .failure(let error):
        self.refreshing = false
        self.status.stringValue = error.localizedDescription
        self.finishCheck(error: error.localizedDescription)
      default: self.refreshing = false
      }
    }
  }

  // A selection made while refreshing belongs to the still-displayed files.
  // The engine resolves their cached paths before remapping to the new order.
  private func finishSearch(_ reply: Reply, rows: [Row], ticket: UInt64) {
    guard refreshing, table.numberOfSelectedRows > 0 else {
      present(reply, rows: rows, ticket: ticket, selection: nil)
      return
    }
    let epoch = selectionEpoch
    engine.perform({ try decode(cn_selected($0, ticket, false)) }) { [weak self] result in
      guard let self, ticket == self.generation, !self.quitting else { return }
      guard self.selectionEpoch == epoch else {
        self.finishSearch(reply, rows: rows, ticket: ticket)
        return
      }
      let saved = try? result.get()
      self.present(reply, rows: rows, ticket: ticket, selection: saved?.status == "ok" ? saved : nil)
    }
  }

  private func present(_ reply: Reply, rows: [Row], ticket: UInt64, selection: Reply?) {
    let background = refreshing
    refreshing = false
    cancelPageWork()
    replacingRows = true
    selectionEpoch &+= 1
    displayed = ticket
    highlights = reply.highlights ?? []
    displayedSensitive = criteria.sensitive
    fuzzyHighlights = FuzzyHighlights(terms: reply.fuzzy_terms ?? [], fold: flags & 8 != 0)
    lastTime = reply.search_and_sort_ms ?? reply.search_ms
    total = reply.total ?? 0
    let prior = background ? pages : ResultPages()
    pages = ResultPages(rows)
    if background { pages.reuseMetadata(rows, from: prior) }
    var restored = IndexSet()
    for pair in selection?.ranges ?? [] where pair.count == 2 && pair[0] >= 0 && pair[0] < pair[1] && pair[1] <= total {
      restored.insert(integersIn: pair[0]..<pair[1])
    }
    confirmedEpoch = restored.isEmpty ? nil : selectionEpoch
    if !background && table.selectedRow >= 0 { table.deselectAll(nil) }
    let reloaded = table.updateRowCount(total)
    if !background, total > 0, table.visibleRect.minY > 0 { table.scrollRowToVisible(0) }
    if restored != table.selectedRowIndexes { table.selectRowIndexes(restored, byExtendingSelection: false) }
    if !reloaded { refreshCells() }
    replacingRows = false
    scheduleViewport()
    updatePreview(paths: selection?.paths)
    updateStatus()
    updateEmpty()
    if scopeUpdating { poll() }
    if checkOutput != nil, !checkingWorkspace {
      if #available(macOS 14, *), let directory = AppProfile.argument("--classic-screens") {
        checkingWorkspace = true
        Task { @MainActor in
          do {
            try await checkWorkspace(directory)
            checkTable()
          } catch { finishCheck(error: error.localizedDescription) }
        }
      } else { checkTable() }
    }
  }

  private var requestedFolder: PersonalFolder? {
    guard !readOnly, preferences["localSearchEnabled"] as? Bool != false,
      let folder = PersonalFolder.addressed(in: criteria.query, directory: criteria.directory),
      let state = localSearchAccess?.folders[folder.key], state == .permission || state == .unreadable else { return nil }
    return folder
  }

  private var emptyState: ClassicWorkspace.EmptyState? {
    guard current, total == 0, !busy, !scopeUpdating else { return nil }
    if indexWarning != nil { return .rescan }
    if let folder = requestedFolder { return .missing(folder) }
    if !criteria.query.isEmpty || !criteria.directory.isEmpty || collection != .all { return .noMatch }
    if readOnly { return .snapshot }
    return preferences["localSearchEnabled"] as? Bool == false ? .rescan : .scope
  }

  @objc private func emptyAction() {
    switch emptyState {
    case .missing, .scope: showPrivacy()
    case .snapshot: chooseIndex()
    case .rescan: rescan()
    case .noMatch: resetSearch()
    case .none: break
    }
  }

  private func updateEmpty() {
    if ready { retryScan.isHidden = busy || total == 0 || indexWarning == nil }
    workspace.showEmpty(emptyState)
  }

  private func updateStatus() {
    workspace.timing.stringValue = lastTime.map { $0 < 1 ? "< 1 ms" : "\(Int($0.rounded())) ms" } ?? ""
    let selected = table.numberOfSelectedRows
    if let warning = indexWarning, !busy { status.stringValue = "\(warning.rawValue) · \(total.formatted()) 个结果" }
    else if total == 0 && (busy || scopeUpdating) { status.stringValue = "正在更新索引" }
    else { status.stringValue = (selected > 0 ? "已选 \(selected.formatted()) 项 · " : "") + "\(total.formatted()) 个结果" }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { total }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column else { return nil }
    let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? ResultCell
      ?? ResultCell.make(column.identifier)
    let item = rowAt(row)
    // Start a visible miss during layout so decoding overlaps the first paint.
    // Prepared rows outside the viewport must not occupy the bounded queue.
    if item == nil, !replacingRows, current, pending.count < ResultPages.maxPending {
      let start = ResultPages.start(row)
      if !pending.contains(start), tableView.rect(ofRow: row).intersects(tableView.visibleRect) {
        loadPage(start)
      }
    }
    configure(cell, column: column.identifier, item: item)
    return cell
  }

  private func configure(_ cell: ResultCell, column: NSUserInterfaceItemIdentifier, item: Row?) {
    renderer.configure(cell, row: item, column: column, highlights: highlights, sensitive: displayedSensitive,
      fuzzy: fuzzyHighlights, root: root, offline: offlineCatalog)
  }

  // AppKit may prepare rows beyond the clip view. Update those too, without
  // creating views for the other rows in a page or disturbing the selection.
  private func refreshCells(in range: Range<Int>? = nil) {
    table.enumerateAvailableRowViews { [self] view, index in
      guard index >= 0, index < total, range?.contains(index) != false else { return }
      configure(view, item: rowAt(index))
    }
  }

  private func configure(_ view: NSTableRowView, item: Row?, metadataOnly: Bool = false) {
    for offset in 0..<view.numberOfColumns {
      guard let cell = view.view(atColumn: offset) as? ResultCell, let key = cell.identifier else { continue }
      if metadataOnly && (key.rawValue == "Name" || key.rawValue == "Path") { continue }
      configure(cell, column: key, item: item)
    }
  }

  private func cancelPageWork() {
    pageRevision &+= 1
    pending.removeAll()
    if !fetchingMetadata.isEmpty {
      metadataQueue.cancelAllOperations()
      fetchingMetadata.removeAll()
    }
  }

  private func fetchMetadata(_ row: Row) {
    let index = row.index
    guard fetchingMetadata[index] == nil else { return }
    let operation = RowMetadataOperation(row: row) { [weak self] work, result in
      guard let self, self.fetchingMetadata[index] === work else { return }
      self.fetchingMetadata.removeValue(forKey: index)
      guard self.current, !work.isCancelled, self.pages[index] == row else { return }
      self.pages[index] = result
      if let view = self.table.rowView(atRow: index, makeIfNecessary: false) {
        self.configure(view, item: result, metadataOnly: result.is_directory == row.is_directory)
      }
    }
    fetchingMetadata[index] = operation
    metadataQueue.addOperation(operation)
  }

  private func rowAt(_ row: Int) -> Row? { pages[row] }

  // Resolve the latest viewport once per run-loop turn. Only the visible
  // metadata columns may start filesystem work, never AppKit's lookahead rows.
  @objc private func scheduleViewport() {
    guard current, total > 0, !viewportScheduled else { return }
    viewportScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.viewportScheduled = false
      self.updateViewport()
    }
  }

  private var shown: Bool { window.isVisible && !window.isMiniaturized && !NSApp.isHidden }

  private func updateViewport() {
    guard current, shown else { return }
    let visible = table.rows(in: table.visibleRect)
    guard visible.location < total, visible.length > 0 else { return }
    for start in ResultPages.starts(in: visible, total: total) where !pages.containsPage(start) {
      // The engine is serial. Don't put a long tail of obsolete scroll positions
      // in front of new searches. Each completion rechecks the actual viewport.
      if pending.count >= ResultPages.maxPending { break }
      loadPage(start)
    }
    guard !offlineCatalog else { return }
    let needsMetadata = table.tableColumns.contains {
      !$0.isHidden && $0.identifier.rawValue != "Name" && $0.identifier.rawValue != "Path"
    }
    for (index, work) in fetchingMetadata where !needsMetadata || !NSLocationInRange(index, visible) {
      work.cancel()
      fetchingMetadata.removeValue(forKey: index)
    }
    guard needsMetadata else { return }
    for index in visible.location..<min(NSMaxRange(visible), total) {
      if let row = pages[index], !row.metadata_loaded { fetchMetadata(row) }
    }
  }

  private func loadPage(_ start: Int) {
    let ticket = displayed, revision = pageRevision
    guard current, pending.insert(start).inserted else { return }
    engine.rows(generation: ticket, start: start) { [weak self] rows in
      guard let self, self.pageRevision == revision, self.displayed == ticket else { return }
      self.pending.remove(start)
      guard self.current, !rows.isEmpty else { return }
      let visible = self.table.rows(in: self.table.visibleRect)
      let replacing = self.pages.containsPage(start)
      let previous = replacing ? self.pages : ResultPages()
      guard self.pages.insert(rows, protecting: visible) else { return }
      if replacing { self.pages.reuseMetadata(rows, from: previous) }
      if !replacing || self.pages.page(at: start) != previous.page(at: start) {
        self.refreshCells(in: start..<(start + rows.count))
      }
      self.scheduleViewport()
    }
  }

  // The engine keeps its result generation valid for attribute-only changes.
  // Keep the visible names and selection while invalidating all other pages.
  private func refreshMetadata() {
    visibleRowsStale = false
    cancelPageWork()
    let visible = table.rows(in: table.visibleRect)
    guard visible.location < total, visible.length > 0 else { pages.removeAll(); return }
    let first = ResultPages.start(visible.location)
    pages.keepOnly(first..<min(NSMaxRange(visible), first + ResultPages.maxPending * ResultPages.length))
    for start in ResultPages.starts(in: visible, total: total).prefix(ResultPages.maxPending) { loadPage(start) }
  }

  private var current: Bool { ready && !quitting && displayed == generation }

  private func allows(_ action: String) -> Bool {
    (current || (refreshing && action == "preview"))
      && ClassicFileActions.allows(action, count: table.numberOfSelectedRows, offline: offlineCatalog)
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !replacingRows else { return }
    selectionEpoch &+= 1
    confirmedEpoch = nil
    guard current || refreshing else { return }
    updateStatus()
    let indices = table.selectedRowIndexes
    if indices.isEmpty { actions.preview.hide() }
    let epoch = selectionEpoch, ticket = displayed
    engine.select(indices, generation: ticket, in: pages) { [weak self] result in
      guard let self, !self.quitting, self.displayed == ticket, self.selectionEpoch == epoch else { return }
      guard case .success(let reply) = result, reply.status == "ok", reply.selection_count == indices.count else {
        self.actions.preview.hide()
        self.status.stringValue = "索引已更新，请重新选择文件。"
        return
      }
      self.confirmedEpoch = epoch
      self.updatePreview(paths: reply.paths)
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
        self.actions.preview.hide()
        self.status.stringValue = "无法定位全部选中项目，请重新选择。"
        return
      }
      completion(paths)
    }
  }

  // Space may arrive before the selected files resolve. Keep one intent, not
  // one task per key press. A new selection owns the request and Space cancels it.
  private func updatePreview(paths: [String]? = nil) {
    guard actions.preview.active else { return }
    guard allows("preview") else { actions.preview.hide(); return }
    guard current, confirmedEpoch == selectionEpoch else { return }
    guard let paths, paths.count == min(table.numberOfSelectedRows, PreviewController.limit) else {
      resolve(limit: PreviewController.limit) { [weak self] in self?.updatePreview(paths: $0) }
      return
    }
    guard paths.allSatisfy({ $0.hasPrefix("/") }) else { actions.preview.hide(); return }
    actions.preview.followSelection(paths)
  }

  private func perform(_ action: String) {
    if action == "preview" {
      if actions.preview.active { actions.preview.hide(); return }
      guard allows(action) else { return }
      actions.preview.requestSelection()
      updatePreview()
      return
    }
    guard allows(action) else { return }
    if table.numberOfSelectedRows > 4096 {
      status.stringValue = "一次可处理 4,096 个项目，请分批操作。"
      return
    }
    let epoch = selectionEpoch
    let top = ["copyTo", "moveTo", "trash"].contains(action)
    resolve(top: top) { [weak self] paths in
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
  @objc private func quickLook() { perform("preview") }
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
      guard let self, NSEvent.pressedMouseButtons & 1 != 0, self.table.selectedRowIndexes == indices else { return }
      let items = self.renderer.dragItems(paths: paths, indices: indices, origin: origin)
      guard !items.isEmpty else { return }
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

  private var checkingWorkspace = false
  @available(macOS 14, *)
  @MainActor private func checkWorkspace(_ directory: String) async throws {
    let output = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    @MainActor func capture(_ name: String) async throws {
      try await WorkspaceCheck.wait { self.current && self.searchWork == nil }
      try await WorkspaceCheck.capture(window, output, name, settleMS: 240)
    }
    NSApp.appearance = NSAppearance(named: .aqua)
    resetSearch()
    try await capture("classic-light")
    guard privacy.bounds.width < 115, privacy.bounds.height >= 24 else {
      throw messageError("搜索范围按钮过宽或点击区域不足")
    }
    let trailing = workspace.options.convert(workspace.options.bounds, to: workspace).maxX
    guard abs(trailing - workspace.bounds.maxX + 17) <= 1, !workspace.sidebar.isHidden, !workspace.input.prompt.isHidden,
      let editor = field.currentEditor() as? NSTextView else { throw messageError("初始焦点或侧栏错误") }
    if total > 128 {
      let end = total - 1
      table.scrollRowToVisible(end)
      try await WorkspaceCheck.wait { self.rowAt(end) != nil }
      guard let cell = table.view(atColumn: 0, row: end, makeIfNecessary: true) as? ResultCell,
        cell.representedPath == rowAt(end)?.path else { throw messageError("远距离滚动后的文件不一致") }
      table.scrollRowToVisible(0)
      try await WorkspaceCheck.wait { self.rowAt(0) != nil }
    }
    let before = generation
    editor.setMarkedText("wo", selectedRange: NSRange(location: 2, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    guard editor.hasMarkedText(), workspace.input.prompt.isHidden, generation == before else {
      throw messageError("中文组字被遮挡或提前查询")
    }
    try await capture("classic-marked")
    editor.insertText("我", replacementRange: editor.markedRange())
    try await WorkspaceCheck.wait { self.current && self.criteria.query == "我" }
    workspace.input.clear.performClick(nil)
    try await WorkspaceCheck.wait { self.current && self.criteria.query.isEmpty }
    guard !workspace.input.prompt.isHidden else { throw messageError("清空后提示没有恢复") }
    setQuery("海记")
    fuzzy.performClick(nil)
    try await capture("classic-fuzzy")
    guard flags & SearchState.fuzzy != 0 else { throw messageError("模糊搜索开关失效") }
    let match = NSMenuItem()
    match.representedObject = UInt8(1)
    toggleMatch(match)
    guard flags & SearchState.fuzzy == 0 else { throw messageError("路径与模糊搜索互斥失效") }
    resetOptions()
    setQuery("__no_match_classic_ui_fixture__")
    submit()
    try await capture("classic-empty")
    guard total == 0, !workspace.emptyAction.isHiddenOrHasHiddenAncestor else {
      throw messageError("没有显示搜索恢复入口")
    }
    workspace.emptyAction.performClick(nil)
    try await WorkspaceCheck.wait { self.current && self.total > 0 }
    NSApp.appearance = NSAppearance(named: .darkAqua)
    accessWarning.isHidden = false
    toggleDensity()
    let columns = columnMenu()
    guard let created = columns.items.first(where: { ($0.representedObject as? NSTableColumn)?.identifier.rawValue == "Created" }) else {
      throw messageError("缺少创建日期菜单项")
    }
    toggleColumn(created)
    guard (created.representedObject as? NSTableColumn)?.isHidden == false else { throw messageError("列显示失败") }
    toggleColumn(created)
    selectCollection(.documents)
    try await capture("classic-dark")
    guard table.rowHeight == 23, workspace.title.title == FileCollection.documents.title else {
      throw messageError("紧凑布局或分类标题错误")
    }
    toggleDensity()
    setQuery("coding")
    selectCollection(.folders)
    try await WorkspaceCheck.wait { self.current && self.total > 0 }
    window.setContentSize(window.contentMinSize)
    table.selectRowIndexes(IndexSet(integersIn: 0..<min(total, 2)), byExtendingSelection: false)
    window.makeFirstResponder(table)
    try await capture("classic-compact")
    guard workspace.sidebar.isHidden, field.stringValue == "coding", folders.state == .on else {
      throw messageError("窄窗没有保留查询和分类")
    }
    window.setContentSize(NSSize(width: 850, height: 520))
    try await capture("classic-restored")
    guard !workspace.sidebar.isHidden, table.selectedRowIndexes == IndexSet(integersIn: 0..<min(total, 2)) else {
      throw messageError("放宽窗口后选区或侧栏没有恢复")
    }
    showHelpWindow()
    if let helpWindow { try await WorkspaceCheck.capture(helpWindow, output, "classic-help", settleMS: 330) }
    helpWindow?.orderOut(nil)
    showWindow()
  }

  private func checkCompactControls() -> Bool {
    guard let content = window.contentView else {
      finishCheck(error: "Missing AppKit content view")
      return false
    }
    // Exercise the widest header at the minimum window width without probing permissions.
    accessWarning.isHidden = false
    window.setContentSize(window.contentMinSize)
    content.layoutSubtreeIfNeeded()
    func rect(_ view: NSView) -> NSRect {
      let frame = view.alignmentRect(forFrame: view.frame)
      return content.convert(frame, from: view.superview)
    }
    let warning = rect(accessWarning), search = rect(workspace.input), folder = rect(folders), match = rect(fuzzy)
    let options = rect(workspace.options)
    guard content.bounds.width <= window.contentMinSize.width + 1,
      [warning, search, folder, match, options].allSatisfy({ content.bounds.contains($0) }),
      search.width >= 300, search.height >= 38, folder.width >= 36, match.width >= 36,
      !warning.intersects(search), !search.intersects(folder), !folder.intersects(match), !match.intersects(options),
      [folder, match, options].allSatisfy({ abs($0.width - $0.height) <= 0.5 }),
      abs(content.bounds.width - options.maxX - 17) <= 1,
      abs(folder.midY - search.midY) <= 1, abs(match.midY - search.midY) <= 1,
      folders.state == .on, fuzzy.state == .off, privacy.isEnabled else {
      finishCheck(error: "Compact controls: \(content.bounds), \(warning), \(search), \(folder), \(match)")
      return false
    }
    accessWarning.isHidden = true
    content.layoutSubtreeIfNeeded()
    guard rect(workspace.input) == search else {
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

extension ClassicApplication {
  private func item(_ menu: NSMenu, _ title: String, _ action: Selector, value: Any? = nil,
    selected: Bool = false, symbol: String? = nil)
  {
    let command = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
    command.target = self
    command.representedObject = value
    command.state = selected ? .on : .off
    if let symbol { command.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
  }

  @objc private func showCategories(_ sender: NSButton) {
    let menu = NSMenu()
    for entry in FileCollection.allCases {
      if entry == .folders { menu.addItem(.separator()) }
      item(menu, entry.title, #selector(chooseCategory(_:)), value: entry, selected: entry == collection, symbol: entry.symbol)
    }
    menu.popUp(positioning: nil, at: .init(x: 0, y: sender.bounds.maxY), in: sender)
  }

  @objc private func chooseCategory(_ sender: NSMenuItem) {
    if let entry = sender.representedObject as? FileCollection { selectCollection(entry) }
  }

  private static let matchOptions: [(String, UInt8)] = [
    ("忽略变音符号", 8), ("匹配完整单词", 2), ("匹配完整路径", 1), ("正则表达式", 4),
  ]

  @objc private func showOptions(_ sender: NSButton) {
    let menu = NSMenu()
    item(menu, "模糊搜索", #selector(toggleFuzzy), selected: fuzzy.state == .on)
    item(menu, "区分大小写", #selector(toggleSensitive), selected: criteria.sensitive)
    for (label, bit) in Self.matchOptions {
      item(menu, label, #selector(toggleMatch(_:)), value: bit, selected: flags & bit != 0)
    }
    menu.addItem(.separator())
    item(menu, "选取搜索文件夹…", #selector(chooseDirectory), symbol: "folder")
    if !criteria.directory.isEmpty {
      item(menu, "移除文件夹范围", #selector(removeDirectory))
      menu.items.last?.toolTip = criteria.directory
    }
    if hasCriteria { item(menu, "重置匹配选项", #selector(resetOptions)) }
    menu.addItem(.separator())
    item(menu, "按相关性排序", #selector(toggleRelevance), selected: relevanceSorting)
    menu.popUp(positioning: nil, at: .init(x: 0, y: sender.bounds.maxY), in: sender)
  }

  @objc private func toggleSensitive() {
    criteria.sensitive.toggle()
    updateControls()
    submit()
  }
  @objc private func toggleMatch(_ sender: NSMenuItem) {
    guard let bit = sender.representedObject as? UInt8 else { return }
    setFlag(bit, enabled: flags & bit == 0)
  }
  @objc private func chooseDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = "限定范围"
    panel.beginSheetModal(for: window) { [weak self] response in
      guard let self, response == .OK, let url = panel.url else { return }
      self.criteria.directory = SearchState.quoted(url.path)
      self.updateControls()
      self.submit()
    }
  }
  @objc private func removeDirectory() {
    criteria.directory = ""
    updateControls()
    submit()
  }
  @objc private func resetOptions() {
    criteria.flags = 0
    criteria.sensitive = false
    removeDirectory()
  }

  private func columnMenu() -> NSMenu {
    let menu = NSMenu()
    for column in table.tableColumns where column.identifier.rawValue != "Name" {
      item(menu, column.title, #selector(toggleColumn(_:)), value: column, selected: !column.isHidden)
    }
    menu.addItem(.separator())
    item(menu, "紧凑行距", #selector(toggleDensity))
    return menu
  }

  @objc private func displaySettings() {
    if !window.isVisible { showWindow() }
    showDisplay(workspace.display)
  }
  @objc private func showDisplay(_ sender: NSButton) {
    let menu = columnMenu()
    menu.addItem(.separator())
    let theme = preferences["theme"] as? String ?? "system"
    for (key, label) in [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")] {
      item(menu, label, #selector(selectAppearance(_:)), value: key, selected: theme == key)
    }
    item(menu, "关闭透明效果", #selector(toggleOpaque), selected: preferences["opaqueWorkspace"] as? Bool == true)
    menu.addItem(.separator())
    item(menu, "默认使用模糊搜索", #selector(toggleDefaultFuzzy))
    if canRegisterShortcut, preferencesWritable {
      let key = shortcutManager.current ?? ActivationShortcut.configured(in: preferences) ?? .standard
      item(menu, "全局唤起  " + key.label, #selector(toggleShortcut), selected: shortcutManager.current != nil)
    }
    item(menu, "搜索范围…", #selector(showPrivacy))
    item(menu, "完全磁盘访问指南…", #selector(showAccessReminder))
    menu.popUp(positioning: nil, at: .init(x: 0, y: sender.bounds.maxY), in: sender)
  }

  @objc private func toggleShortcut() {
    guard canRegisterShortcut, preferencesWritable else { return }
    let active = shortcutManager.current == nil
    var candidate = preferences
    candidate["shortcutEnabled"] = active
    let previous = preferences
    do {
      try shortcutManager.apply(ActivationShortcut.configured(in: candidate)) {
        preferences = candidate
        if !savePreferences() {
          preferences = previous
          throw messageError("无法保存快捷键设置")
        }
      }
      workspace.display.toolTip = "显示与搜索设置"
    } catch { status.stringValue = error.localizedDescription }
  }

  private func applyDisplayPreferences() {
    let theme = preferences["theme"] as? String
    NSApp.appearance = theme == "dark" ? NSAppearance(named: .darkAqua)
      : (theme == "light" ? NSAppearance(named: .aqua) : nil)
    workspace.sidebar.blendingMode = preferences["opaqueWorkspace"] as? Bool == true ? .withinWindow : .behindWindow
    let hidden = preferences["hiddenColumns"] as? [String] ?? ["Created"]
    for column in table.tableColumns where column.identifier.rawValue != "Name" {
      column.isHidden = hidden.contains(column.identifier.rawValue)
    }
    let height: CGFloat = preferences["compactRows"] as? Bool == true ? 23 : 32
    if table.rowHeight != height { table.rowHeight = height }
    scheduleViewport()
  }

  private func changeDisplay(_ key: String, _ value: Any) {
    let old = preferences[key]
    preferences[key] = value
    if !savePreferences() { preferences[key] = old; return }
    applyDisplayPreferences()
  }
  @objc private func selectAppearance(_ sender: NSMenuItem) {
    if let value = sender.representedObject as? String { changeDisplay("theme", value) }
  }
  @objc private func toggleOpaque() { changeDisplay("opaqueWorkspace", preferences["opaqueWorkspace"] as? Bool != true) }
  @objc private func toggleDensity() { changeDisplay("compactRows", table.rowHeight >= 30) }
  @objc private func toggleColumn(_ sender: NSMenuItem) {
    guard let target = sender.representedObject as? NSTableColumn, target.identifier.rawValue != "Name" else { return }
    let hidden = table.tableColumns.filter { $0 === target ? !$0.isHidden : $0.isHidden }
    changeDisplay("hiddenColumns", hidden.map { $0.identifier.rawValue })
  }

  @objc private func showHelpWindow() {
    if helpWindow == nil {
      let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      panel.title = "搜索语法与示例"
      panel.isReleasedWhenClosed = false
      let entries = SearchHelp.entries.filter { $0.example != nil } + [
        SearchHelpEntry("⌘F · ↓ · ↑", "定位搜索框，向下进入结果。在第一项按 ↑ 返回搜索框。"),
        SearchHelpEntry("⌥⌘F · 模糊搜索", "按顺序匹配文件名中的字符，例如「海记」可以找到「海岸笔记」。"),
        SearchHelpEntry("空格或 ⌘Y · ⌘R · 回车", "快速查看、在访达中显示或打开选中的本机文件。"),
        SearchHelpEntry("⌥⌘C · 拷贝路径", "选中多个文件时，每个路径占一行。"),
      ]
      panel.contentView = NSHostingView(rootView: SyntaxGuide(entries: entries) { [weak self] example in
        guard let self else { return }
        self.helpWindow?.orderOut(nil)
        self.criteria = .initial(fuzzy: false)
        self.collection = .all
        self.setQuery(example)
        self.updateControls()
        self.showWindow()
        self.submit()
      }.font(BrandType.body))
      panel.center()
      helpWindow = panel
    }
    helpWindow?.makeKeyAndOrderFront(nil)
  }
}
