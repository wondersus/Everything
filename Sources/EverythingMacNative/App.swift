import AppKit
import CNative
import Carbon
import Darwin
import SwiftUI

@available(macOS 14, *)
final class AppDelegate: NSObject, NSApplicationDelegate {
  let diskAccessReminder = FullDiskAccessReminder()
  let model: Model
  var window: NSWindow?
  var pendingURL: URL?
  var openSearchScene: (() -> Void)?
  private var windowDelegate: SearchWindowDelegate?
  private var previewResponder: PreviewResponder?
  private var launched = false
  private var started = false
  var benchmark: Benchmark?
  var scrollCheck: ScrollCheck?
  var selectionCheck: SelectionCheck?
  var rescanCheck: RescanCheck?
  var idleCheck: IdleCheck?
  var featureCheck: FeatureCheck?
  var selfCheck: SelfCheck?
  var liveCheck: LiveCheck?
  var helpWindow: NSWindow?
  let shortcutManager = ActivationShortcutManager()
  var handler: EventHandlerRef?
  var monitor: Any?
  var instanceLock: Int32 = -1
  override init() {
    let args = CommandLine.arguments
    let isolated = ["--motion-check", "--ui-check", "--benchmark", "--self-check", "--snapshot", "--live-check",
      "--scroll-check", "--selection-check", "--feature-check", "--icon-check", "--rescan-check",
      "--idle-check"]
      .contains(where: args.contains)
    model = Model(prefs: Preferences(isolated: isolated))
    model.snapshotOnly = isolated
    model.live = !isolated
    super.init()
  }

  @MainActor func attachSearchWindow(_ window: NSWindow) {
    guard self.window == nil else { return }
    self.window = window
    window.identifier = NSUserInterfaceItemIdentifier("EverythingMacSearch")
    windowDelegate = SearchWindowDelegate(forwarding: window.delegate)
    window.delegate = windowDelegate
    let responder = PreviewResponder(preview: model.actions.preview)
    responder.nextResponder = window.nextResponder
    window.nextResponder = responder
    previewResponder = responder
    NotificationCenter.default.addObserver(
      self, selector: #selector(searchWindowVisibilityChanged),
      name: NSWindow.didChangeOcclusionStateNotification, object: window)
    window.titleVisibility = .hidden
    // The SwiftUI scene sizes and restores the window before it is shown.
    startIfReady()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let args = CommandLine.arguments
    if let index = args.firstIndex(of: "--icon-check"), args.indices.contains(index + 1) {
      IconCheck.run(output: args[index + 1])
      return
    }
    NSApp.servicesProvider = self
    launched = true
    if window == nil { DispatchQueue.main.async { self.openSearchScene?() } }
    startIfReady()
  }

  @MainActor private func startIfReady() {
    guard launched, let window = window, !started else { return }
    started = true
    let args = CommandLine.arguments
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    Log.app.notice(
      "EverythingMac \(version ?? "(unbundled)", privacy: .public) started; \(args.dropFirst().joined(separator: " "), privacy: .public)"
    )
    model.startUsageLog()
    let isolated = model.snapshotOnly
    let prefs = model.prefs
    var migrationError: Error?
    if !isolated {
      prefs.applyAppearance()
      do {
        try FileManager.default.createDirectory(
          atPath: Preferences.directory, withIntermediateDirectories: true)
        instanceLock = Darwin.open(
          Preferences.directory + "/instance.lock", O_CREAT | O_WRONLY, 0o600)
        guard instanceLock >= 0, flock(instanceLock, LOCK_EX | LOCK_NB) == 0 else {
          (["local.everything.finder", "local.wanxun.finder"].flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0)
          })
          .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })?
          .activate()
          NSApp.terminate(nil)
          return
        }
        do { _ = try decode(cn_ipc_start(Preferences.directory + "/search.sock")) }
        catch { model.error = "本地查询接口未启动。\(error.localizedDescription)" }
        do { try IndexLocation.migrate(in: Preferences.directory) }
        catch { migrationError = error }
        try prefs.save()
      } catch { model.error = error.localizedDescription }
      if FileManager.default.fileExists(atPath: Preferences.index) {
        model.snapshot = Preferences.index
      }
    }
    if let index = args.firstIndex(of: "--index"), args.indices.contains(index + 1) {
      model.snapshot = args[index + 1]
    }
    // The WindowReader has attached the native field to the scene by this point.
    if let field = model.queryField, field.window === window {
      window.initialFirstResponder = field
    }
    NSApp.setActivationPolicy(.regular)
    showWindow()
    if !isolated { diskAccessReminder.start(in: window) }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self else { return event }
      return self.key(event)
    }
    if !isolated {
      prefs.applyShortcut = { [weak self] shortcut, save in
        guard let self else { return try save() }
        try self.shortcutManager.apply(shortcut, saving: save)
        self.model.shortcutMessage = nil
      }
      registerShortcut()
    }
    let grants = isolated ? 0 : PersonalFolderAccess.confirmedMask()
    model.engine.configureLocalSearch(!isolated && prefs.localSearchEnabled, granted: grants) { [weak self] access in
      guard let self, !self.model.closed else { return }
      self.model.localSearchAccess = access
      self.startIndex(in: window, args: args, migrationError: migrationError)
    }
  }

  @MainActor private func startIndex(in window: NSWindow, args: [String], migrationError: Error?) {
    let isolated = model.snapshotOnly
    if let index = args.firstIndex(of: "--feature-check"), args.indices.contains(index + 1) {
      featureCheck = FeatureCheck(model: model, window: window, delegate: self, output: args[index + 1])
      featureCheck?.start()
      return
    }
    if let i = args.firstIndex(of: "--motion-check"), args.indices.contains(i + 1) {
      Task { await SidebarMotionCheck().run(model, window: window, output: args[i + 1]) }
    }
    if let i = args.firstIndex(of: "--ui-check"), args.indices.contains(i + 1) {
      WorkspaceCheck.run(model, window, URL(fileURLWithPath: args[i + 1]))
    }
    if let index = args.firstIndex(of: "--benchmark"), args.indices.contains(index + 1) {
      benchmark = Benchmark(model: model, window: window, output: args[index + 1])
      benchmark?.start()
    }
    if let index = args.firstIndex(of: "--self-check"), args.indices.contains(index + 1) {
      selfCheck = SelfCheck(model: model, output: args[index + 1])
      selfCheck?.start()
    }
    if let index = args.firstIndex(of: "--scroll-check"), args.indices.contains(index + 1) {
      scrollCheck = ScrollCheck(model: model, window: window, output: args[index + 1])
      scrollCheck?.start()
    }
    if let index = args.firstIndex(of: "--live-check"), args.indices.contains(index + 1) {
      liveCheck = LiveCheck(model: model, output: args[index + 1])
      liveCheck?.start()
      return
    }
    if let index = args.firstIndex(of: "--rescan-check"), args.indices.contains(index + 2) {
      rescanCheck = RescanCheck(model: model, output: args[index + 1], index: args[index + 2])
      rescanCheck?.start()
      return
    }
    if let index = args.firstIndex(of: "--idle-check"), args.indices.contains(index + 2) {
      idleCheck = IdleCheck(
        model: model, window: window, output: args[index + 1], index: args[index + 2])
      idleCheck?.start()
      return
    }
    if let index = args.firstIndex(of: "--selection-check"), args.indices.contains(index + 1) {
      selectionCheck = SelectionCheck(model: model, window: window, output: args[index + 1])
      selectionCheck?.start()
      return
    }
    if let error = migrationError {
      model.error = "Cannot migrate the existing index: \(error.localizedDescription). The original index has been preserved."
      model.status = "Index unavailable"
      model.showNotices()
      return
    }
    if FileManager.default.fileExists(atPath: model.snapshot) || isolated {
      model.load()
    } else {
      model.scan(reason: "there is no saved index")
    }
  }
  @objc func showSearchHelp() {
    if helpWindow == nil {
      let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 600),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      panel.title = "搜索语法与快捷键"
      panel.isReleasedWhenClosed = false
      let content = NSHostingView(rootView: SearchHelpView(prefs: model.prefs) { [weak self] example in
        guard let self = self else { return }
        self.helpWindow?.orderOut(nil)
        self.showWindow()
        self.model.restoreSearch(SearchState(query: example, directory: "", sensitive: self.model.sensitive))
      }.everythingTypography())
      if #available(macOS 26, *) {
        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        panel.contentView = backdrop
        content.frame = backdrop.bounds
        content.autoresizingMask = [.width, .height]
        backdrop.addSubview(content)
      } else {
        panel.contentView = content
      }
      panel.center(); helpWindow = panel
    }
    helpWindow?.makeKeyAndOrderFront(nil)
  }
  @objc func searchWindowVisibilityChanged() { model.searchWindowVisibilityChanged() }
  @objc func showWindow() {
    guard let window = window else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    model.focusSearch()
  }
  @objc func toggleWindow() {
    guard let window = window else { return }
    if window.isVisible && NSApp.isActive { window.orderOut(nil) } else { showWindow() }
  }
  func registerShortcut() {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, context in
        guard let context = context else { return OSStatus(eventNotHandledErr) }
        let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async {
          if !delegate.model.recordingShortcut { delegate.toggleWindow() }
        }
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    do { try shortcutManager.apply(model.prefs.shortcut) }
    catch { model.shortcutMessage = error.localizedDescription }
  }

  func key(_ event: NSEvent) -> NSEvent? {
    guard let window = window, window.isKeyWindow else { return event }
    // While an input method composes text (such as Pinyin candidates), Return,
    // Escape, and the arrow keys choose or cancel candidates; this monitor runs first.
    if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
    guard window.attachedSheet == nil, !model.libraryOpen, !model.matchOptionsOpen,
      event.window == nil || event.window === window else { return event }
    let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
    if modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "f" {
      selectSearchText()
      return nil
    }
    let editingQuery = model.activeQueryEditor != nil
    if modifiers.isEmpty && event.keyCode == 53 {
      if editingQuery && model.activeTab == "files" && !model.query.isEmpty { model.query = "" }
      else if editingQuery && model.activeTab == "events" && !model.eventFilter.isEmpty { model.eventFilter = "" }
      else { window.orderOut(nil) }
      return nil
    }
    if editingQuery && model.activeTab == "files", event.keyCode == 125 || event.keyCode == 126 {
      if modifiers == .option { model.navigateHistory(event.keyCode == 126 ? -1 : 1); return nil }
      if modifiers.isEmpty && event.keyCode == 125 {
        model.rememberQuery()
        model.tableAction?("down")
        return nil
      }
    }
    return event
  }
  func selectSearchText() {
    model.focusSearch()
    if let editor = model.activeQueryEditor, !editor.hasMarkedText() {
      editor.selectAll(nil)
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showWindow()
    // The existing window is shown; SwiftUI must not open another one.
    return window == nil
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard started, !model.closeFinished else { return .terminateNow }
    model.close { error in
      if let error = error {
        let alert = NSAlert()
        alert.messageText = "无法保存本机索引"
        alert.informativeText = error.localizedDescription
        alert.runModal()
      }
      self.featureCheck?.didFinishTermination(error)
      NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) {
    if let monitor = monitor { NSEvent.removeMonitor(monitor) }
    try? shortcutManager.apply(nil)
    if let handler = handler { RemoveEventHandler(handler) }
    if instanceLock >= 0 { Darwin.close(instanceLock) }
  }
}

@main struct Main {
  @MainActor static func main() {
    if CommandLine.arguments.contains("--probe") {
      Probe.run()
      return
    }
    BrandType.register()
    Log.forwardEngineMessages()
    if #available(macOS 14, *), !CommandLine.arguments.contains("--classic-ui"),
      AppProfile.argument("--classic-check") == nil
    {
      if let output = AppProfile.argument("--sort-check") { SortCheck.run(output: output) }
      else { EverythingMacApp.main() }
    } else {
      ClassicApplication.run()
    }
  }
}

@available(macOS 14, *)
struct EverythingMacApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @Environment(\.openWindow) private var openWindow

  private var model: Model { delegate.model }
  private var showsMenuBarIcon: Binding<Bool> {
    Binding(
      get: { model.prefs.tray && !model.snapshotOnly },
      set: { inserted in
        guard !model.snapshotOnly, inserted != model.prefs.tray else { return }
        do { try model.prefs.update { $0.tray = inserted } }
        catch { model.error = error.localizedDescription }
      })
  }

  var body: some Scene {
    let _ = delegate.openSearchScene = { openWindow(id: "search") }
    Window("Everything", id: "search") {
      ContentView(model: delegate.model)
        .environmentObject(delegate.diskAccessReminder)
        .everythingTypography()
        .modifier(WindowMaterial(workspace: true, opaque: model.prefs.opaqueWorkspace))
        .background(WindowReader { delegate.attachSearchWindow($0) })
        .onOpenURL { delegate.route($0) }
        .onChange(of: model.ready) { if model.ready, let url = delegate.pendingURL {
          delegate.pendingURL = nil; delegate.route(url)
        } }
    }
    .windowToolbarStyle(.unified)
    .defaultSize(width: 1140, height: 720)
    .commands { SearchCommands(delegate: delegate) }
    Settings {
      SettingsContent(model: delegate.model).everythingTypography()
        .modifier(WindowMaterial())
    }
    MenuBarExtra("Everything", systemImage: "magnifyingglass", isInserted: showsMenuBarIcon) {
      Button("打开Everything") { delegate.showWindow() }
      Divider()
      Button("退出Everything") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
  }
}

// Keep query, selection and export availability changes local to the menus.
@available(macOS 14, *)
private struct SearchCommands: Commands {
  let delegate: AppDelegate
  private var model: Model { delegate.model }

  /// File commands act on the results table only when it has keyboard focus,
  /// so they never take shortcuts from the search fields.
  private var canActOnFiles: Bool {
    model.activeTab == "files" && model.resultsFocused && model.hasSelection
  }
  private var liveUpdates: Binding<Bool> {
    Binding(get: { model.live }, set: { enabled in
      model.live = enabled
      model.liveUpdatesPausedByUser = !enabled
      Log.app.notice("Live updates turned \(enabled ? "on" : "off", privacy: .public)")
      model.setLive()
    })
  }

  var body: some Commands {
    // The index and selection belong to one search window.
    CommandGroup(replacing: .newItem) {
      Button("新建搜索标签页") { model.newQueryTab() }.keyboardShortcut("t")
      Button(model.tabs.count > 1 ? "关闭标签页" : "关闭窗口") {
        if model.tabs.count > 1 && delegate.window?.isKeyWindow == true { model.closeQueryTab(model.tabIndex); return }
        NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: nil, from: nil)
      }.keyboardShortcut("w")
    }
    CommandGroup(after: .newItem) {
      Divider()
      Button("打开") { model.actions.perform("open") }
        .keyboardShortcut("o").disabled(!canActOnFiles)
      Button("在访达中显示") { model.actions.perform("reveal") }
        .keyboardShortcut("r").disabled(!canActOnFiles)
      Button("快速查看") { model.actions.perform("preview") }
        .keyboardShortcut("y").disabled(!canActOnFiles)
      Button("拷贝路径") { model.actions.perform("paths") }
        .keyboardShortcut("c", modifiers: [.command, .option]).disabled(!canActOnFiles)
      Divider()
      Button("从 ETP 获取清单…") { model.remoteOpen = true }.disabled(model.scanning || model.loading)
      Button("导出搜索结果…") { model.exportResults() }
        .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!model.ready || model.searching)
      Button("返回本机索引") { model.restoreLocalIndex() }.disabled(!model.snapshotOnly || model.prefs.isolated)
      Button("打开索引或 EFU 清单…") { model.choose() }
        .keyboardShortcut("o", modifiers: [.command, .shift])
        .disabled(model.scanning || model.loading || model.closed)
    }
    CommandGroup(after: .textEditing) {
      Button("搜索") { delegate.selectSearchText() }.keyboardShortcut("f")
    }
    CommandGroup(before: .toolbar) {
      Picker("显示", selection: Bindable(model).activeTab) {
        Text("文件").keyboardShortcut("1").tag("files")
        Text("事件").keyboardShortcut("2").tag("events")
      }
      .pickerStyle(.inline)
      Divider()
    }
    CommandMenu("搜索") {
      Button("后退") { model.travel(backward: true) }.keyboardShortcut("[")
        .disabled(model.tabs[model.tabIndex].back.isEmpty && model.tabs[model.tabIndex].state == model.currentSearchState)
      Button("前进") { model.travel(backward: false) }.keyboardShortcut("]")
        .disabled(model.tabs[model.tabIndex].forward.isEmpty)
      Button("下一个标签页") { model.selectQueryTab((model.tabIndex + 1) % model.tabs.count) }
        .keyboardShortcut(.tab, modifiers: .control).disabled(model.tabs.count < 2)
      Button("上一个标签页") { model.selectQueryTab((model.tabIndex + model.tabs.count - 1) % model.tabs.count) }
        .keyboardShortcut(.tab, modifiers: [.control, .shift]).disabled(model.tabs.count < 2)
      Divider()
      Button("高级搜索…") { model.advancedOpen = true }.keyboardShortcut("f", modifiers: [.command,.shift])
      Toggle("模糊搜索", isOn: Bindable(model).fuzzySearch)
        .keyboardShortcut("f", modifiers: [.command, .option])
        .disabled(model.activeTab != "files")
      Toggle("按相关性排序", isOn: Bindable(model).relevanceSorting).disabled(model.activeTab != "files")
      Button("搜索记录和书签") { model.libraryOpen = true }.keyboardShortcut("d", modifiers: [.command,.shift])
      Button("文件信息") { model.inspectOpen.toggle() }.keyboardShortcut("i", modifiers: [.command,.option])
    }
    CommandMenu("索引") {
      if model.snapshotOnly {
        Button("开启实时更新") { model.enableLive() }
          .disabled(!model.ready || model.prefs.isolated || model.closed || model.offlineCatalog)
      } else {
        Toggle("实时更新", isOn: liveUpdates).disabled(!model.ready || model.scanning)
      }
      Divider()
      Button("重新扫描") { model.rescan() }
        .keyboardShortcut("r", modifiers: [.command, .option])
        .disabled(!(model.ready || model.needsIndex) || model.scanning || model.snapshotOnly)
      Button("取消扫描") { cn_cancel_scan() }.disabled(!model.scanning)
    }
    CommandGroup(replacing: .help) {
      Button("完全磁盘访问指南…") {
        delegate.showWindow()
        delegate.diskAccessReminder.present()
      }.disabled(model.prefs.isolated)
      Button("搜索语法与快捷键") { delegate.showSearchHelp() }
        .keyboardShortcut("/")
      Button("完整使用手册") {
        if let url = Bundle.main.url(forResource: "USER_GUIDE", withExtension: "md") {
          model.actions.preview.show([url.path], followsSelection: false)
        }
      }

    }
  }
}
