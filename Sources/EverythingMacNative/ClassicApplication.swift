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
  private let accessReminder = FullDiskAccessReminder()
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
    criteria = .initial(fuzzy: preferences["defaultFuzzy"] as? Bool == true)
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
        setQuery(query)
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
    try? shortcutManager.apply(nil)
    if lock >= 0 { Darwin.close(lock) }
  }

  @MainActor private func buildWindow() {
    window.title = "Everything"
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
      (workspace.helpButton, #selector(showHelpWindow)), (workspace.emptyAction, #selector(resetSearch)),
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

  func windowDidBecomeKey(_ notification: Notification) { workspace.input.needsDisplay = true }
  func windowDidResignKey(_ notification: Notification) { workspace.input.needsDisplay = true }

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
    addMenu("显示", [("显示与搜索设置…", #selector(displaySettings), ","),
      ("紧凑行距", #selector(toggleDensity), "")])
    addMenu("窗口", [("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
      ("缩放", #selector(NSWindow.performZoom(_:)), "")])
    addMenu("帮助", [("搜索语法与示例", #selector(showHelpWindow), "/"),
      ("完全磁盘访问指南…", #selector(showAccessReminder), "")])
    NSApp.mainMenu = menu
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if let column = menuItem.representedObject as? NSTableColumn {
      menuItem.state = column.isHidden ? .off : .on
      return preferencesWritable
    }
    if menuItem.action == #selector(rescan) { return !busy && checkOutput == nil }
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
    workspace.showEmpty(false)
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
    workspace.showEmpty(false)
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
    root = reply.root ?? "/"
    updateControls()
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
      setQuery("coding")
      collection = .folders
      updateControls()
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
    guard !field.isComposing, criteria.query != field.stringValue else { return }
    criteria.query = field.stringValue
    workspace.showEmpty(false)
    generation &+= 1
    cn_cancel()
    searchWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.submit() }
    searchWork = work
    let delay = preferences["debounce"] as? Int ?? 0
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds([35, 100, 300].contains(delay) ? delay : 0), execute: work)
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
    if !background { workspace.showEmpty(false) }
    engine.search(query: criteria.query, directory: criteria.directory, sensitive: criteria.sensitive, generation: ticket,
      sort: sort, flags: flags, category: collection.query, omitted: hidden) { [weak self] result in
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
    displayedSensitive = criteria.sensitive
    fuzzyHighlights = FuzzyHighlights(terms: reply.fuzzy_terms ?? [], fold: flags & 8 != 0)
    lastTime = reply.search_and_sort_ms ?? reply.search_ms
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
    updateEmpty()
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

  private func updateEmpty() {
    workspace.showEmpty(current && !busy && !scopeUpdating && total == 0, filtered: canReset)
  }

  private func updateStatus() {
    workspace.timing.stringValue = lastTime.map { $0 < 1 ? "< 1 ms" : "\(Int($0.rounded())) ms" } ?? ""
    let selected = table.numberOfSelectedRows
    if total == 0 && (busy || scopeUpdating) { status.stringValue = "正在更新索引" }
    else { status.stringValue = (selected > 0 ? "已选 \(selected.formatted()) 项 · " : "") + "\(total.formatted()) 个结果" }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { total }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column else { return nil }
    let key = column.identifier.rawValue
    let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? ResultCell
      ?? ResultCell.make(column.identifier)
    guard let label = cell.textField else { return cell }
    guard let entry = rowAt(row) else {
      if key == "Modified" || key == "Created" { cell.setDate(nil, formatter: dates) }
      label.stringValue = ""
      label.toolTip = nil
      cell.awaitingIcon = false
      cell.imageView?.image = nil
      scheduleViewport()
      return cell
    }
    switch key {
    case "Name":
      cell.setText(label, DisplayPath.name(entry.path, offline: offlineCatalog),
        highlights: highlights, sensitive: displayedSensitive, fuzzy: fuzzyHighlights)
      label.toolTip = entry.path
      setIcon(entry, on: cell)
    case "Path":
      let parent = DisplayPath.parent(entry.path, offline: offlineCatalog)
      cell.setText(label, DisplayPath.readable(parent, root: root, offline: offlineCatalog),
        highlights: highlights, sensitive: displayedSensitive)
      label.toolTip = parent
    default:
      setMetadata(entry, column: key, cell: cell)
      if !entry.metadata_loaded && !offlineCatalog { fetchMetadata(entry) }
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
      cell.setDate(column == "Created" ? entry.created : entry.modified, formatter: dates)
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
      for key in ["Size", "Modified", "Created"] {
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

  // Resolve the final visible range once per run-loop turn, even when AppKit
  // requests every column in multiple intermediate viewports during one scroll.
  @objc private func scheduleViewport() {
    guard current, total > 128, !viewportScheduled else { return }
    viewportScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.viewportScheduled = false
      guard self.current else { return }
      let visible = self.table.rows(in: self.table.visibleRect)
      guard visible.location != NSNotFound, visible.length > 0 else { return }
      for start in stride(from: visible.location / 128 * 128, to: min(NSMaxRange(visible), self.total), by: 128)
        where self.pages[start] == nil {
        self.loadPage(start)
      }
    }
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
        SearchHelpEntry("空格 · ⌘R · 回车", "快速查看、在访达中显示或打开选中的本机文件。"),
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
