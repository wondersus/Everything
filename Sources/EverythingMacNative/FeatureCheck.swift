import AppKit
import CNative
import Carbon
import SwiftUI
import os

// End-to-end feature checks use only disposable files and isolated preferences.
@MainActor
@available(macOS 14, *)
final class FeatureCheck {
  let model: Model
  let window: NSWindow
  unowned let delegate: AppDelegate
  let output: String
  var checks: [String] = []
  private var failure: String?
  private var completed = false
  init(model: Model, window: NSWindow, delegate: AppDelegate, output: String) {
    self.model = model
    self.window = window
    self.delegate = delegate
    self.output = output
  }
  func check(_ condition: @autoclosure () -> Bool, _ description: String) throws {
    guard condition() else { throw messageError(description) }
    checks.append(description)
  }
  func waitFor(_ condition: () -> Bool) async throws {
    for _ in 0..<200 {
      if condition() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    throw messageError("Timed out: \(model.status), \(model.error ?? "")")
  }
  func search(_ query: String) async throws {
    model.query = query
    model.changed()
    model.submit()
    try await waitFor { !model.searching }
  }

  /// Exercises the actual sheet and both actions without changing a system privacy setting.
  func checkDiskAccessReminder(in profile: URL) async throws {
    let keys = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
    try check(PersonalFolder.allCases.map(\.key) == keys &&
      keys.enumerated().allSatisfy { index, key in
        let folder = PersonalFolder(rawValue: UInt8(index))
        return folder?.key == key &&
          PersonalFolder.addressed(in: "path:~/\(key)/sample", directory: "") == folder &&
          PersonalFolder.addressed(in: "", directory: "\(NSHomeDirectory())/\(key)") == folder &&
          PersonalFolder.addressed(in: "\(key)Archive/sample", directory: "") == nil
      }, "Standard folder identifiers and path hints cover all six user folders without prefix collisions")
    let files = FileManager.default
    try files.createDirectory(at: profile, withIntermediateDirectories: true)
    let marker = profile.appendingPathComponent("full-disk-onboarding-v2")
    let status = OSAllocatedUnfairLock(initialState: FullDiskAccessStatus.denied)
    let reads = OSAllocatedUnfairLock(initialState: 0)
    var settingsURLs: [String] = []
    let legacyPane = "x-apple.systempreferences:com.apple.preference.security"
    let modernPane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    func reminder(_ directory: URL, version: Int = 27, minor: Int = 0) -> FullDiskAccessReminder {
      FullDiskAccessReminder(profile: directory, guide: DiskAccessGuide(majorVersion: version, minorVersion: minor), probe: {
        reads.withLock { $0 += 1 }
        return status.withLock { $0 }
      }, openSettings: { settingsURLs.append($0.absoluteString); return true })
    }
    func button(_ title: String, in view: NSView?) -> NSButton? {
      if let candidate = view as? NSButton, candidate.title == title { return candidate }
      for subview in view?.subviews ?? [] {
        if let match = button(title, in: subview) { return match }
      }
      return nil
    }
    func press(_ title: String) throws {
      guard let action = button(title, in: window.attachedSheet?.contentView) else {
        throw messageError("Missing permission alert button " + title)
      }
      action.performClick(nil)
    }

    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    try await waitFor { self.window.isKeyWindow && NSApp.isActive }
    do {
      let fresh = reminder(profile, version: 12)
      model.focusSearch()
      let blocker = NSAlert()
      blocker.messageText = "测试窗口"
      blocker.beginSheetModal(for: window) { _ in }
      fresh.start(in: window)
      try await waitFor { fresh.needsAttention }
      try check(window.attachedSheet === blocker.window && !files.fileExists(atPath: marker.path),
                "The first permission reminder waits for the current sheet")
      window.endSheet(blocker.window)
      try await waitFor { self.window.attachedSheet != nil && self.window.attachedSheet !== blocker.window }
      try check(!files.fileExists(atPath: marker.path) &&
        button("打开系统偏好设置", in: window.attachedSheet?.contentView) != nil,
        "Monterey uses System Preferences and showing the sheet alone does not mark it complete")
      if let sheet = window.attachedSheet { try await render(sheet, suffix: "monterey-guide") }
      try press("稍后")
      try await waitFor { self.window.attachedSheet == nil }
      try check(fresh.needsAttention && settingsURLs.isEmpty && files.fileExists(atPath: marker.path),
        "Later acknowledges the guide, keeps the badge and leaves Settings closed")
      try await waitFor { self.window.isKeyWindow }
      try check(model.activeQueryEditor != nil, "The search field regains focus after Later")
    }
    do {
      let returning = reminder(profile, minor: 3)
      returning.start(in: window)
      try await waitFor { returning.needsAttention && self.window.isKeyWindow && NSApp.isActive }
      try check(window.attachedSheet == nil, "Reopening with denied access shows only the badge")
      let readsAtLaunch = reads.withLock { $0 }
      for _ in 0..<8 {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
      }
      returning.present()
      try check(window.attachedSheet != nil, "Clicking the badge attaches its sheet in the same event")
      if let sheet = window.attachedSheet { try await render(sheet, suffix: "privacy-guide") }
      returning.present()
      try press("打开系统设置")
      try await waitFor { self.window.attachedSheet == nil && !settingsURLs.isEmpty }
      try check(returning.needsAttention && settingsURLs == [modernPane + "?Privacy_AllFiles"],
        "The badge opens the privacy row once on macOS 27.3")
      let brand = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 672, height: 60),
        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
      brand.isReleasedWhenClosed = false
      brand.contentView = NSHostingView(rootView: HStack(spacing: 12) {
        ForEach([184, 209, 255], id: \.self) { width in
          SidebarBrand().frame(width: CGFloat(width))
        }
      }.environmentObject(returning).everythingTypography())
      brand.center()
      brand.orderFront(nil)
      defer { brand.close() }
      try await render(brand, suffix: "brand-attention")
      let names = frames("sidebar-app-name", in: brand)
      let badges = frames("full-disk-access-reminder", in: brand)
      try check(names.count == 3 && badges.count == 3 && zip(names, badges).allSatisfy {
        !$0.isEmpty && (4...13).contains($1.minX - $0.maxX) && abs($0.midY - $1.midY) <= 2
      }, "Permission actions sit beside the wordmark at minimum, standard and wide sidebar sizes")
      status.withLock { $0 = .granted }
      returning.refresh()
      try await waitFor { !returning.needsAttention }
      try await render(brand, suffix: "brand-granted")
      try check(frames("sidebar-app-name", in: brand) == names
        && frames("full-disk-access-reminder", in: brand).isEmpty,
        "Clearing the permission badge leaves the title geometry unchanged")
      try check(window.attachedSheet == nil, "Confirming access clears the returning launch badge")
      try check(reads.withLock { $0 } == readsAtLaunch + 1,
                "Focus changes and opening or closing the reminder do not repeat the permission probe")
    }
    for major in [12, 13, 14, 15, 26, 27] {
      let guide = DiskAccessGuide(majorVersion: major)
      try check(guide.path.contains("完全磁盘访问权限") &&
        guide.path.hasPrefix(major == 12 ? "安全性与隐私 → 隐私" : "隐私与安全性") &&
        guide.settingsPane == legacyPane && guide.enable.contains("解锁") == (major == 12) &&
        guide.folderAccess.contains("搜索范围") == (major < 14),
        "macOS \(major) uses the matching privacy path and folder entry")
    }
    for (major, minor, needsClick) in [(27, 2, false), (27, 3, true), (27, 4, true), (28, 0, true)] {
      let guide = DiskAccessGuide(majorVersion: major, minorVersion: minor)
      let pane = needsClick ? modernPane : legacyPane
      var attempts: [String] = []
      guide.openSystemSettings { url in
        attempts.append(url.absoluteString)
        return attempts.count == 2
      }
      try check(guide.path.contains("再点「完全磁盘访问权限」这一行") == needsClick &&
        attempts == [pane + "?Privacy_AllFiles", pane],
        "macOS \(major).\(minor) matches the displayed step, anchor and fallback")
    }
    try files.removeItem(at: marker)
    for name in ["preferences.json", IndexLocation.filename, IndexLocation.legacyFilename, "full-disk-reminder-seen"] {
      try Data().write(to: profile.appendingPathComponent(name))
    }
    status.withLock { $0 = .unknown }
    do {
      let upgraded = reminder(profile, version: 13)
      let hidden = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                            styleMask: [.titled], backing: .buffered, defer: false)
      hidden.center()
      upgraded.start(in: hidden)
      try await waitFor { upgraded.needsAttention }
      try check(hidden.attachedSheet == nil, "Setup waits for a hidden window to return")
      hidden.makeKeyAndOrderFront(nil)
      try await waitFor { hidden.attachedSheet != nil }
      try check(button("打开系统设置", in: hidden.attachedSheet?.contentView) != nil,
        "An inconclusive check, old profile, indexes and legacy marker do not suppress the Ventura guide")
      hidden.endSheet(hidden.attachedSheet!, returnCode: .abort)
      try await waitFor { hidden.attachedSheet == nil && hidden.isKeyWindow }
      try check(!files.fileExists(atPath: marker.path), "An interrupted sheet is retried on the next launch")
      hidden.orderOut(nil)
      window.makeKeyAndOrderFront(nil)
    }
    status.withLock { $0 = .granted }
    do {
      let allowed = reminder(profile, minor: 2)
      allowed.start(in: window)
      try await waitFor { self.window.attachedSheet != nil }
      if let sheet = window.attachedSheet { try await render(sheet, suffix: "welcome") }
      try press("开始搜索")
      try await waitFor { self.window.attachedSheet == nil && files.fileExists(atPath: marker.path) }
      try check(!allowed.needsAttention && settingsURLs.count == 1,
        "A positive probe offers immediate search without silently skipping setup")
      allowed.present()
      try await waitFor { self.window.attachedSheet != nil }
      try press("打开系统设置")
      try await waitFor { self.window.attachedSheet == nil && settingsURLs.count == 2 }
      try check(!allowed.needsAttention && settingsURLs.last == legacyPane + "?Privacy_AllFiles",
        "Help keeps the direct link through macOS 27.2 even without a badge")
      status.withLock { $0 = .denied }
      NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
      try await waitFor { allowed.needsAttention && self.window.isKeyWindow && NSApp.isActive }
      try check(window.attachedSheet == nil, "Revoking access after onboarding shows only the badge")
    }

    try files.removeItem(at: marker)
    // A stalled check must not block first use or publish a stale denial.
    let attempts = OSAllocatedUnfairLock(initialState: 0)
    let releaseRead = DispatchSemaphore(value: 0)
    let racing = FullDiskAccessReminder(profile: profile, probe: {
      let first = attempts.withLock { $0 += 1; return $0 == 1 }
      if first {
        _ = releaseRead.wait(timeout: .now() + 12)
        return .denied
      }
      return .granted
    })
    var publishedDenial = false
    let observation = racing.$needsAttention.sink { if $0 { publishedDenial = true } }
    defer { releaseRead.signal(); observation.cancel() }
    racing.start(in: window)
    try await waitFor { attempts.withLock { $0 } == 1 }
    for _ in 0..<8 {
      NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    }
    try await waitFor { self.window.attachedSheet != nil }
    try check(!files.fileExists(atPath: marker.path), "A stalled probe still shows the guide")
    try press("稍后")
    releaseRead.signal()
    try await waitFor { attempts.withLock { $0 } == 2 && self.window.attachedSheet == nil && files.fileExists(atPath: marker.path) }
    try check(attempts.withLock { $0 } == 2 && !publishedDenial && window.attachedSheet == nil,
              "Overlapping foreground checks read once more and discard the obsolete denial")
  }

  func checkGeneralPreferences(in directory: URL) throws {
    let scope = Model()
    scope.root = scope.prefs.root
    try check(!scope.scopeDiffersFromPreferences(), "CLI snapshot reuses the same scope without the implicit Data volume alias")
    scope.loadedIgnores = ["/System/Volumes/Data", directory.path]
    try check(scope.scopeDiffersFromPreferences(), "An actual difference in excluded folders still requires a rebuild")
    let appearance = NSApp.appearance
    defer { NSApp.appearance = appearance }
    let url = directory.appendingPathComponent("preferences.json")
    let prefs = Preferences(fileURL: url)
    try check(!prefs.opaqueWorkspace, "A new profile keeps the default workspace material")
    try check(!prefs.defaultFuzzy, "A new profile starts with ordinary search")
    prefs.defaultFuzzy = true
    prefs.opaqueWorkspace = true
    prefs.apply(["theme": "system"])
    try check(!prefs.opaqueWorkspace, "Older profiles keep the default workspace material")
    try check(!prefs.defaultFuzzy, "An older profile keeps ordinary search")
    let replacement = ActivationShortcut(key: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey))
    let conflict = ActivationShortcut(key: UInt32(kVK_ANSI_X), modifiers: UInt32(cmdKey))
    var handles: [OpaquePointer: ActivationShortcut] = [:]
    var next = 0
    let manager = ActivationShortcutManager(
      register: { shortcut in
        if shortcut == conflict { throw messageError("Simulated conflict") }
        next += 1
        let handle = OpaquePointer(bitPattern: next)!
        handles[handle] = shortcut
        return handle
      }, unregister: { handles[$0] = nil })
    prefs.applyShortcut = manager.apply
    try manager.apply(prefs.shortcut)
    try prefs.update {
      $0.theme = "dark"
      $0.opaqueWorkspace = true
      $0.defaultFuzzy = true
      $0.debounce = 300
    }
    try prefs.setShortcut(replacement)
    let saved = try Data(contentsOf: url)
    let reloaded = Preferences(fileURL: url)
    try check(reloaded.opaqueWorkspace, "Opaque workspace survives reopening")
    try check(reloaded.defaultFuzzy, "Fuzzy search default survives reopening")
    let isolated = Preferences(isolated: true)
    isolated.apply(reloaded.values)
    let tabs = Model(prefs: isolated)
    try check(tabs.fuzzySearch && tabs.tabs[0].state == tabs.currentSearchState,
      "Startup and the initial tab agree on fuzzy search")
    tabs.setMatchFlag(8, enabled: true)
    tabs.setMatchFlag(4, enabled: true)
    try check(!tabs.fuzzySearch && tabs.matchFlags == 12, "Regex replaces fuzzy and keeps folding")
    tabs.fuzzySearch = true
    try check(tabs.matchFlags == SearchState.fuzzy | 8, "Fuzzy replaces incompatible modes in one edit")
    isolated.defaultFuzzy = false
    tabs.newQueryTab()
    try check(!tabs.fuzzySearch, "A new tab uses the current default")
    tabs.selectQueryTab(0)
    try check(tabs.fuzzySearch && tabs.matchFlags & 8 != 0, "The original tab retains its match flags")
    let match = FuzzyHighlights(terms: ["海记"])
    try check(Set(match.ranges(in: "🔎海岸笔记.md", sensitive: false)) ==
      Set([NSRange(location: 2, length: 1), NSRange(location: 5, length: 1)]),
      "Discontinuous highlights preserve original UTF-16 offsets")
    try check(
      reloaded.shortcut == replacement && reloaded.debounce == 300 && reloaded.theme == "dark"
        && NSApp.appearance?.name == .darkAqua && Array(handles.values) == [replacement],
      "General settings take effect and survive reopening")
    reloaded.restoreDefaults()
    try check(!reloaded.defaultFuzzy, "Restoring defaults disables fuzzy search")
    try check(!reloaded.opaqueWorkspace, "Restoring defaults restores the workspace material")
    let registered = handles
    let conflicted = (try? prefs.setShortcut(conflict)) == nil
    try check(
      conflicted && prefs.shortcut == replacement && handles == registered
        && (try? Data(contentsOf: url)) == saved, "Shortcut conflict preserves the saved registration")
    let fm = FileManager.default
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    do {
      defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
      let changeFailed = (try? prefs.update {
        $0.debounce = 0
        $0.opaqueWorkspace = false
        $0.defaultFuzzy = false
        $0.theme = "light"
      }) == nil
      let replaceFailed = (try? prefs.setShortcut(.standard)) == nil
      let disableFailed = (try? prefs.setShortcut(nil)) == nil
      try check(
        changeFailed && replaceFailed && disableFailed && prefs.debounce == 300 && prefs.theme == "dark"
          && prefs.opaqueWorkspace && prefs.defaultFuzzy
          && NSApp.appearance?.name == .darkAqua && prefs.shortcut == replacement
          && manager.current == replacement && handles == registered && (try? Data(contentsOf: url)) == saved,
        "A failed write preserves search delay, appearance, shortcut and the original registration")
    }
    try prefs.setShortcut(nil)
    try check(
      handles.isEmpty && manager.current == nil && Preferences(fileURL: url).shortcut == nil,
      "Disabling a shortcut saves and releases its registration")
  }

  /// Input methods such as Pinyin compose marked text before a candidate is chosen.
  /// App updates must not reset it, and Escape and the arrow keys belong to the
  /// input method until the text is committed. Drives the field editor through the
  /// same text input calls an input method makes.
  func checkInputMethodComposition() async throws {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    model.focusSearch()
    try await waitFor { self.window.isKeyWindow && self.window.firstResponder is NSTextView }
    guard let editor = window.firstResponder as? NSTextView else {
      throw messageError("Search field editor is missing")
    }
    let committed = model.query
    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    editor.setMarkedText(
      "ni", selectedRange: NSRange(location: 2, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(nanoseconds: 400_000_000)
    try check(
      editor.hasMarkedText() && model.query == committed && !model.searching,
      "Text being composed by an input method is not searched")
    if let host = model.queryField?.superview {
      let capsule = window.convertToScreen(host.convert(host.bounds, to: nil))
      let candidate = editor.firstRect(forCharacterRange: editor.markedRange(), actualRange: nil)
      try check(candidate.height > 0 && candidate.width > 0 &&
        capsule.insetBy(dx: -1, dy: -1).contains(candidate),
        "The input method candidate anchor stays inside the visible search capsule")
    } else { throw messageError("Search capsule missing while composing") }
    model.submit(background: true)
    try await waitFor { !self.model.searching }
    model.status = "Composing"
    try await Task.sleep(nanoseconds: 300_000_000)
    let intact = editor.hasMarkedText() && editor.string == committed + "ni"
    try check(
      intact,
      "App updates keep text being composed"
        + (intact ? "" : " (marked: \(editor.hasMarkedText()), text: \(editor.string))"))
    let keys: [(String, UInt16, String)] = [
      ("Escape", 53, "\u{1b}"), ("Down Arrow", 125, "\u{f701}"), ("Up Arrow", 126, "\u{f700}"),
    ]
    for (name, keyCode, character) in keys {
      guard
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: character,
          charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode)
      else { throw messageError("Cannot create the \(name) key event") }
      try check(delegate.key(event) === event, "\(name) goes to the input method while composing")
    }
    try check(
      window.isVisible && editor.hasMarkedText(), "Escape while composing keeps the window and text")
    editor.insertText("你", replacementRange: editor.markedRange())
    try await waitFor { self.model.query == committed + "你" }
    try check(!editor.hasMarkedText(), "Choosing a candidate commits the composed text for search")
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    try check(model.activeQueryEditor === editor, "Search shortcuts identify the active field editor by ownership")
    delegate.selectSearchText()
    try check(editor.selectedRange().length == (editor.string as NSString).length, "Command-F selects the complete committed query")
    if let advanced = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "F",
      charactersIgnoringModifiers: "F", isARepeat: false, keyCode: 3) {
      try check(delegate.key(advanced) === advanced, "Command-Shift-F reaches the advanced-search menu command")
    }
    if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
      try check(delegate.key(escape) == nil && model.query.isEmpty && window.isVisible,
        "Escape clears a committed search and keeps the window visible")
    }
    try await search(committed)
  }
  /// Browsing history with Option-Up/Down leaves its order alone; Return records.
  func checkHistoryNavigation() async throws {
    let states = ["history-a", "history-b", "history-c"].map {
      SearchState(query: $0, directory: "", sensitive: false)
    }
    model.library.clearHistory()
    states.forEach(model.library.record)
    let order = model.library.recent.map(\.state)
    for _ in 0..<2 {
      model.navigateHistory(-1)
      try await waitFor { !self.model.searching }
    }
    try await Task.sleep(nanoseconds: 300_000_000)
    try check(
      model.currentSearchState == states[1] && model.library.recent.map(\.state) == order,
      "Browsing history with Option-Up does not reorder it")
    model.rememberQuery()
    try check(
      model.library.recent.first?.state == states[1], "Return records the browsed search")
    model.library.clearHistory()
  }
  /// F2 selects the name without its extension, so typing replaces only the name.
  func checkRenameSelection(_ path: String) throws {
    var selected: NSRange?
    let opened = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
      guard let alert = NSApp.modalWindow else { return }
      guard ProcessInfo.processInfo.systemUptime - opened > 0.3 else { return }
      selected = (alert.firstResponder as? NSTextView)?.selectedRange()
      timer.invalidate()
      NSApp.stopModal(withCode: .alertSecondButtonReturn)
    }
    RunLoop.main.add(timer, forMode: .common)
    model.actions.rename([path])
    timer.invalidate()
    try check(
      selected == NSRange(location: 0, length: 6)
        && FileManager.default.fileExists(atPath: path),
      "Rename selects the name without its extension"
        + (selected == NSRange(location: 0, length: 6) ? "" : " (selected \(String(describing: selected)))"))
  }
  /// Closing Settings while recording a shortcut must not leave the recorder taking
  /// keys typed in the search window.
  func checkRecorderAfterClosingSettings(_ settings: NSWindow, appMenu: NSMenu, index: Int)
    async throws
  {
    model.settingsTab = "general"
    appMenu.performActionForItem(at: index)
    try await Task.sleep(nanoseconds: 300_000_000)
    // The recorder is the first button on the General tab; recordingShortcut
    // confirms that pressing it started recording.
    func firstButton(in view: NSView) -> NSView? {
      if view.identifier?.rawValue == "EverythingShortcutRecorder" { return view }
      return view.subviews.lazy.compactMap { firstButton(in: $0) }.first
    }
    guard let content = settings.contentView, let record = firstButton(in: content) else {
      throw messageError("Cannot find the shortcut recorder")
    }
    guard let button = record as? NSButton else { throw messageError("Recorder is not a native button") }
    button.performClick(nil)
    try await waitFor { self.model.recordingShortcut }
    settings.performClose(nil)
    try await waitFor { !self.model.recordingShortcut }
    let shortcut = model.prefs.shortcut
    window.makeKeyAndOrderFront(nil)
    model.focusSearch()
    try await waitFor { self.window.isKeyWindow }
    guard
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "k",
        charactersIgnoringModifiers: "k", isARepeat: false, keyCode: UInt16(kVK_ANSI_K))
    else { throw messageError("Cannot create a key event") }
    NSApp.sendEvent(event)
    try await Task.sleep(nanoseconds: 100_000_000)
    try check(
      model.prefs.shortcut == shortcut,
      "Closing Settings while recording leaves keys in the search window alone")
    model.settingsTab = "index"
  }
  /// Check native header drags, wide trailing fill and compact width recovery.
  func checkColumnResizing() async throws {
    func table(in view: NSView?) -> ResultsView? {
      if let table = view as? ResultsView { return table }
      return (view?.subviews ?? []).lazy.compactMap { table(in: $0) }.first
    }
    guard let table = table(in: window.contentView), let header = table.headerView,
      let scroll = table.enclosingScrollView, let resetMenu = header.menu
    else { throw messageError("Cannot find the results table header") }
    func widths() -> [String: CGFloat] {
      Dictionary(uniqueKeysWithValues: table.tableColumns.map { ($0.identifier.rawValue, $0.width) })
    }
    // A restored window can be compact. Test trailing fill where the preferred
    // widths actually fit, then cross the compression threshold separately.
    window.setContentSize(.init(width: 1140, height: 720))
    try await waitFor { scroll.contentView.bounds.width > 830 }
    let flexible = table.tableColumns.last(where: { !$0.isHidden })?.identifier.rawValue
    let before = widths()
    let savedBeforeResize = model.prefs.tableColumns
    let size = window.contentView?.bounds.size ?? .zero
    let visible = scroll.frame.width
    // Wider than the columns: autoresizing would make the last column take up the
    // rest of the window and give back whatever a divider drag takes.
    let extra = max(0, table.frame.width - scroll.contentView.bounds.width) + 200
    window.setContentSize(NSSize(width: size.width + extra, height: size.height))
    window.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(nanoseconds: 100_000_000)
    let widened = scroll.frame.width
    let wide = widths()
    try check(model.prefs.tableColumns == savedBeforeResize,
      "A passive window resize does not change saved column widths")
    let edge = NSPoint(x: header.headerRect(ofColumn: 0).maxX - 1, y: header.bounds.midY)
    let start = header.convert(edge, to: nil)
    func mouse(_ type: NSEvent.EventType, dx: CGFloat) -> NSEvent? {
      NSEvent.mouseEvent(
        with: type, location: NSPoint(x: start.x + dx, y: start.y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }
    guard let down = mouse(.leftMouseDown, dx: 0), let drag = mouse(.leftMouseDragged, dx: 60),
      let up = mouse(.leftMouseUp, dx: 60)
    else { throw messageError("Cannot create mouse events") }
    window.postEvent(drag, atStart: false)
    window.postEvent(up, atStart: false)
    header.mouseDown(with: down)
    let dragged = widths()
    try check(model.prefs.tableColumns["Name"] == Double(dragged["Name"]!), "A header drag updates the saved column width")
    try check(
      dragged["Name"]! > wide["Name"]!
        && dragged.allSatisfy { $0.key == "Name" || $0.key == flexible || $0.value == wide[$0.key] },
      "Dragging a column keeps non-fill neighboring columns at their widths")
    window.setContentSize(size)
    window.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(nanoseconds: 100_000_000)
    try check(
      widened > visible && wide.allSatisfy { $0.key == flexible || before[$0.key] == $0.value } && widths().allSatisfy { $0.key == flexible || dragged[$0.key] == $0.value },
      "Only the trailing visible column absorbs window width changes")
    let overrides = model.prefs.tableColumns
    window.setContentSize(.init(width: 790, height: 515))
    try await waitFor { scroll.contentView.bounds.width < 700 }
    if let last = table.tableColumns.lastIndex(where: { !$0.isHidden }) {
      try check(header.headerRect(ofColumn: last).maxX <= scroll.contentView.bounds.width + 1,
        "The compact viewport fits all default columns")
    }
    try check((widths()["Name"] ?? 0) < (dragged["Name"] ?? 0)
      && model.prefs.tableColumns == overrides, "A compact viewport preserves the intended column widths")
    window.setContentSize(size)
    try await waitFor { scroll.contentView.bounds.width > 830 }
    try check(widths().allSatisfy { $0.key == flexible || dragged[$0.key] == $0.value }
      && model.prefs.tableColumns == overrides, "Widening a compact viewport restores the dragged widths")
    guard let reset = resetMenu.items.firstIndex(where: { $0.representedObject as? String == "columns" }) else { throw messageError("Missing column reset menu") }
    resetMenu.performActionForItem(at: reset)
    try check(model.prefs.tableColumns.isEmpty, "Reset Column Widths clears saved overrides")
    try check(
      ResultsTable.columns.allSatisfy { ($0.name == flexible || widths()[$0.name] == $0.width) },
      "Reset Column Widths restores the default widths")
  }
  func start() {
    Task { @MainActor in
      do {
        try await run()
        finish(nil)
      } catch { finish(error.localizedDescription) }
    }
  }
  func run() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "everything-features-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    try await checkDiskAccessReminder(in: temp.appendingPathComponent("permission-reminder"))
    let migrationDirectory = temp.appendingPathComponent("index-migration")
    try FileManager.default.createDirectory(at: migrationDirectory, withIntermediateDirectories: true)
    let legacyIndex = migrationDirectory.appendingPathComponent(IndexLocation.legacyFilename)
    let currentIndex = migrationDirectory.appendingPathComponent(IndexLocation.filename)
    let indexBytes = Data("existing index bytes".utf8)
    try indexBytes.write(to: legacyIndex)
    try check(
      IndexLocation.existingIndex(in: migrationDirectory.path) == legacyIndex.path
        && !FileManager.default.fileExists(atPath: currentIndex.path),
      "Read-only index resolution finds the legacy index without migrating")
    try IndexLocation.migrate(in: migrationDirectory.path)
    let migratedBytes = try Data(contentsOf: currentIndex)
    try check(
      migratedBytes == indexBytes && !FileManager.default.fileExists(atPath: legacyIndex.path),
      "Index migration preserves bytes and removes only the legacy filename")
    try Data("older index".utf8).write(to: legacyIndex)
    try IndexLocation.migrate(in: migrationDirectory.path)
    let retainedBytes = try Data(contentsOf: currentIndex)
    try check(
      retainedBytes == indexBytes && FileManager.default.fileExists(atPath: legacyIndex.path)
        && IndexLocation.existingIndex(in: migrationDirectory.path) == currentIndex.path,
      "An existing renamed index takes precedence without overwriting either file")
    let freshDirectory = temp.appendingPathComponent("fresh-install")
    try IndexLocation.migrate(in: freshDirectory.path)
    try check(
      IndexLocation.existingIndex(in: freshDirectory.path)
        == freshDirectory.appendingPathComponent(IndexLocation.filename).path,
      "Fresh installations use the EverythingMac index filename")
    let libraryURL = temp.appendingPathComponent("library.json")
    let library = SearchLibrary(url: libraryURL)
    let original = SearchState(query: "report", directory: "/docs", sensitive: true)
    for i in 0..<105 {
      library.record(SearchState(query: "q\(i)", directory: "", sensitive: false))
    }
    library.record(original)
    library.record(original)
    try check(
      library.recent.count == 100 && library.recent.first?.state == original,
      "History deduplicates and retains 100 states")
    try library.save(name: "Reports", state: original)
    do {
      try library.save(name: " reports ", state: original)
      throw messageError("Duplicate saved name accepted")
    } catch { if error.localizedDescription == "Duplicate saved name accepted" { throw error } }
    let id = library.saved[0].id
    try library.save(name: "Work reports", state: original, id: id)
    try check(
      library.saved.count == 1 && library.saved[0].name == "Work reports",
      "Saved searches rename without duplication")
    try library.flush()
    let restored = SearchLibrary(url: libraryURL)
    try check(
      restored.saved[0].state == original && restored.recent.count == 100,
      "History and saved state survive reload")
    restored.clearHistory()
    try restored.flush()
    try check(
      SearchLibrary(url: libraryURL).recent.isEmpty && restored.saved.count == 1,
      "Clear History preserves saved searches")
    restored.deleteSaved(id)
    try restored.flush()
    try check(SearchLibrary(url: libraryURL).saved.isEmpty, "Saved search deletion persists")
    let corrupt = temp.appendingPathComponent("corrupt.json")
    let broken = Data("broken".utf8)
    try broken.write(to: corrupt)
    let blocked = SearchLibrary(url: corrupt)
    blocked.record(original)
    try blocked.flush()
    let preserved = try Data(contentsOf: corrupt)
    try check(
      blocked.error != nil && preserved == broken, "Unreadable library is reported and preserved")

    let preferencesURL = temp.appendingPathComponent("preferences.json")
    let prefs = Preferences(fileURL: preferencesURL)
    prefs.shortcut = ActivationShortcut(
      key: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | shiftKey))
    prefs.patterns = "node_modules\n*.log"
    try prefs.save()
    let draft = Preferences(isolated: true)
    draft.apply(prefs.values)
    try check(draft.shortcut == prefs.shortcut, "Preferences draft preserves configured shortcut")
    draft.patterns = "["
    do {
      try draft.validate()
      throw messageError("Invalid pattern accepted")
    } catch { if error.localizedDescription == "Invalid pattern accepted" { throw error } }
    checks.append("Invalid exclusion is rejected before save")
    draft.patterns = "*.log"
    let previousPatterns = model.prefs.patterns
    model.scanning = true
    do {
      try model.savePreferences(draft)
      throw messageError("Saved preferences during scan")
    } catch { if error.localizedDescription == "Saved preferences during scan" { throw error } }
    model.scanning = false
    try check(
      model.prefs.patterns == previousPatterns,
      "Active scan rejects configuration save without losing preferences")
    let loaded = Preferences(fileURL: preferencesURL)
    try check(
      loaded.shortcut == prefs.shortcut && loaded.patterns == prefs.patterns,
      "Shortcut and exclusions survive preferences reload")
    loaded.shortcut = nil
    try loaded.save()
    try check(Preferences(fileURL: preferencesURL).shortcut == nil, "Disabled shortcut persists")
    let unreadableFolder = temp.appendingPathComponent("unreadable")
    try FileManager.default.createDirectory(at: unreadableFolder, withIntermediateDirectories: true)
    let unreadableURL = unreadableFolder.appendingPathComponent("preferences.json")
    try broken.write(to: unreadableURL)
    let setAside = Preferences(fileURL: unreadableURL)
    try check(
      setAside.loadError?.contains("“preferences (unreadable).json”") == true
        && (try? Data(contentsOf: unreadableFolder.appendingPathComponent(
          "preferences (unreadable).json"))) == broken
        && !FileManager.default.fileExists(atPath: unreadableURL.path),
      "Unreadable preferences are reported and kept under another name")
    try broken.write(to: unreadableURL)
    try check(
      Model(prefs: Preferences(fileURL: unreadableURL)).notices.first?.contains(
        "“preferences (unreadable 2).json”") == true,
      "Another unreadable file keeps the first and is shown once an index loads")
    try setAside.save()
    try check(
      Preferences(fileURL: unreadableURL).loadError == nil,
      "Preferences saved after an unreadable file read normally")
    // A file that cannot be set aside, here because every name is taken, is never
    // overwritten, although the folder is writable.
    for attempt in 3...100 {
      try Data().write(
        to: unreadableFolder.appendingPathComponent("preferences (unreadable \(attempt)).json"))
    }
    try broken.write(to: unreadableURL)
    let stuck = Preferences(fileURL: unreadableURL)
    let stuckSaved = (try? stuck.save()) != nil
    try check(
      stuck.loadError?.contains("not saved") == true && !stuckSaved
        && (try? Data(contentsOf: unreadableURL)) == broken,
      "Unreadable preferences that cannot be moved are never overwritten")
    try checkGeneralPreferences(in: temp.appendingPathComponent("general"))
    let actual = ActivationShortcutManager()
    try actual.apply(
      ActivationShortcut(key: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | cmdKey)))
    try actual.apply(nil)
    checks.append("Real global shortcut registration and release")

    let root = temp.appendingPathComponent("files")
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("node_modules/nested"), withIntermediateDirectories: true)
    try Data("invoice report".utf8).write(to: root.appendingPathComponent("report.txt"))
    try Data("hidden".utf8).write(to: root.appendingPathComponent("node_modules/nested/hidden.txt"))
    let reply: Reply = try await withCheckedThrowingContinuation { continuation in
      model.engine.scan(root: root.path, ignores: [], includes: [], patterns: ["node_modules"]) {
        continuation.resume(with: $0)
      }
    }
    model.root = reply.root ?? root.path
    model.loadedPatterns = reply.exclusion_patterns ?? []
    model.ready = true
    try check(model.loadedPatterns == ["node_modules"], "Scan bridge returns active patterns")
    try await search("hidden")
    try check(model.total == 0, "Native search excludes pruned descendants")
    for entry in SearchHelp.entries {
      if let example = entry.example {
        let fixtureExample = example.replacingOccurrences(of: "~/Documents", with: model.root)
          .replacingOccurrences(of: "~/Downloads", with: model.root)
        try await search(fixtureExample)
        try check(model.error == nil, "Help example accepted: \(example)")
      }
    }
    try await search("report")
    try check(model.total == 1, "Native fixture query matches")
    model.library.clearHistory()
    model.rememberQuery()
    try check(
      model.library.recent.first?.state.query == "report",
      "Entering results records a successful search")
    let state = SearchState(query: "report", directory: model.root, sensitive: true)
    let before = model.generation
    model.restoreSearch(state)
    try await waitFor { !model.searching }
    try await Task.sleep(nanoseconds: 250_000_000)
    try check(
      model.generation == before + 1 && model.currentSearchState == state && model.total == 1,
      "Restoration publishes all fields with one search")
    try await search("file: report")
    try await Task.sleep(nanoseconds: 2_100_000_000)
    try check(
      model.library.recent.first?.state.query == "file: report",
      "Two-second pause records a successful search")
    try await search("report.txt")
    model.library.clearHistory()
    try await Task.sleep(nanoseconds: 2_100_000_000)
    try check(
      model.library.recent.isEmpty, "Cleared history stays cleared past pending recording deadline")
    model.submit(background: true)
    try await waitFor { !model.searching }
    try check(model.library.recent.isEmpty, "Background refresh does not enter history")
    try await search("size:abc")
    try await Task.sleep(nanoseconds: 2_100_000_000)
    try check(
      model.error != nil && model.library.recent.isEmpty, "Failed query is excluded from history")
    model.error = nil
    try await checkHistoryNavigation()
    try await search("report")
    // A message about an earlier action, such as a partial move to the Trash,
    // survives background refreshes; a search the user starts clears it.
    let actionMessage = "Moved 1 of 2 items to the Trash."
    model.error = actionMessage
    model.submit(background: true)
    try await waitFor { !model.searching }
    try check(model.error == actionMessage, "Background refresh keeps an earlier action's message")
    try await search("report")
    try check(model.error == nil, "A new search clears an earlier action's message")
    try checkRenameSelection(model.root + "/report.txt")
    try await checkInputMethodComposition()
    try await checkColumnResizing()
    try model.library.save(name: "Report preset", state: state)
    window.setContentSize(NSSize(width: 800, height: 600))
    try await render(window, suffix: "results")
    try await checkIndexControls(in: temp)
    let recent = SearchState(query: "report", directory: "", sensitive: false)
    model.library.record(recent)
    model.libraryOpen = true
    let remove = "从历史中移除「\(recent.detail)」"
    try await waitFor {
      self.window.childWindows?.contains { WorkspaceCheck.frame(.button, remove, in: $0) != nil } == true
    }
    guard let popover = window.childWindows?.first(where: { WorkspaceCheck.frame(.button, remove, in: $0) != nil }),
      let saved = model.library.saved.last else { throw messageError("未显示书签和搜索记录") }
    try await render(popover, suffix: "library")
    guard let menu = frames("bookmark-menu-\(saved.id)", in: popover).first,
      let deletion = WorkspaceCheck.frame(.button, remove, in: popover)
    else { throw messageError("书签或历史记录缺少行内操作") }
    try check([menu, deletion].allSatisfy { $0.width >= 24 && $0.height >= 24 && popover.frame.contains($0) }
      && abs(menu.midX - deletion.midX) <= 1, "Bookmark menus and history removal share a visible hit column")
    model.libraryOpen = false
    model.matchOptionsOpen = true
    try await waitFor { self.window.childWindows?.contains(where: {
      WorkspaceCheck.frame(.button, "选取搜索文件夹", in: $0) != nil
    }) == true }
    guard let options = window.childWindows?.first(where: {
      WorkspaceCheck.frame(.button, "选取搜索文件夹", in: $0) != nil
    }) else { throw messageError("匹配选项弹层缺失") }
    try await render(options, suffix: "match-options")
    if #available(macOS 26, *) {
      try WorkspaceCheck.checkFolderRow(in: options, field: "文件夹范围", action: "选取搜索文件夹")
    }
    model.matchOptionsOpen = false
    guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
      let settingsIndex = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," })
    else { throw messageError("SwiftUI Settings command is missing") }
    model.settingsTab = "general"
    appMenu.performActionForItem(at: settingsIndex)
    try await Task.sleep(nanoseconds: 300_000_000)
    guard let settings = NSApp.windows.first(where: {
      $0.identifier?.rawValue == "EverythingMacSettings"
    }) else { throw messageError("SwiftUI Settings window is missing") }
    try check(settings.isVisible && window.attachedSheet == nil, "Settings opens in an independent SwiftUI window")
    try await render(settings, suffix: "general")
    try await checkGeneralPickers(settings)
    try await checkSettingsTabs(settings)
    try await render(settings, suffix: "preferences")
    func rootField(in view: NSView?) -> NSTextField? {
      guard let view = view else { return nil }
      if let field = view as? NSTextField, field.placeholderString == "索引根目录的绝对路径" { return field }
      return view.subviews.lazy.compactMap { rootField(in: $0) }.first
    }
    guard let field = rootField(in: settings.contentView), settings.makeFirstResponder(field),
      let rootEditor = settings.firstResponder as? NSTextView else {
      throw messageError("Cannot focus Settings root field")
    }
    rootEditor.selectAll(nil)
    rootEditor.insertText("/discard-this-draft", replacementRange: rootEditor.selectedRange())
    try await Task.sleep(nanoseconds: 100_000_000)
    try check(field.stringValue == "/discard-this-draft", "Settings draft accepts edits")
    settings.performClose(nil)
    try await Task.sleep(nanoseconds: 100_000_000)
    let savedRoot = model.prefs.root
    model.prefs.root = "/updated-while-settings-closed"
    appMenu.performActionForItem(at: settingsIndex)
    try await Task.sleep(nanoseconds: 300_000_000)
    try check(settings.isVisible, "Settings reopens after closing")
    do { try await waitFor { rootField(in: settings.contentView)?.stringValue == self.model.prefs.root } }
    catch { throw messageError("Settings field after reopen: \(rootField(in: settings.contentView)?.stringValue ?? "missing"), expected \(model.prefs.root), current window \(NSApp.keyWindow === settings)") }
    try check(rootField(in: settings.contentView)?.stringValue == model.prefs.root,
      "Reopening Settings discards unsaved edits and reads current preferences")
    // A scan that saves the folders as it resolved them, such as /private/tmp for
    // /tmp, updates open Settings unless they were edited.
    model.prefs.root = "/resolved-while-settings-open"
    try await waitFor { rootField(in: settings.contentView)?.stringValue == self.model.prefs.root }
    guard let openField = rootField(in: settings.contentView), settings.makeFirstResponder(openField),
      let openEditor = settings.firstResponder as? NSTextView else {
      throw messageError("Cannot focus Settings root field")
    }
    openEditor.selectAll(nil)
    openEditor.insertText("/edited-in-settings", replacementRange: openEditor.selectedRange())
    model.prefs.root = "/resolved-again"
    try await Task.sleep(nanoseconds: 200_000_000)
    try check(
      rootField(in: settings.contentView)?.stringValue == "/edited-in-settings",
      "Open Settings follow saved folders a scan rewrote, keeping edits")
    settings.performClose(nil)
    model.prefs.root = savedRoot
    try await checkRecorderAfterClosingSettings(settings, appMenu: appMenu, index: settingsIndex)
    try check(window.contentView?.bounds.width == 800, "Native layout renders at minimum width")
    delegate.showSearchHelp()
    try await Task.sleep(nanoseconds: 300_000_000)
    try check(delegate.helpWindow?.isVisible == true, "Search help opens in a native window")
    if let help = delegate.helpWindow {
      try await render(help, suffix: "help")
      guard let copy = WorkspaceCheck.frame(.button, "拷贝「按名称查找」示例", in: help),
        let use = WorkspaceCheck.frame(.button, "使用「按名称查找」示例", in: help)
      else { throw messageError("帮助示例缺少行内操作") }
      try check(copy.height >= 24 && abs(copy.height - use.height) <= 1 && abs(copy.midY - use.midY) <= 1
        && use.minX - copy.maxX >= 6, "Copy and use example retain separate aligned click targets")
    }
    delegate.helpWindow?.orderOut(nil)
    delegate.showWindow()
    window.performClose(nil)
    try check(!window.isVisible && !model.closed, "Closing search hides the window and keeps the engine alive")
    delegate.showWindow()
    try check(window.isVisible, "Search reopens after closing")
    window.miniaturize(nil)
    delegate.showWindow()
    try check(!window.isMiniaturized && window.isVisible, "Activation restores a minimized search window")
    try await waitFor { NSApp.isActive && self.window.isKeyWindow }
    delegate.toggleWindow()
    try check(!window.isVisible, "Activation shortcut hides the visible search window")
    delegate.toggleWindow()
    try check(window.isVisible, "Activation shortcut reopens the search window")
    window.orderOut(nil)
    var pid = ProcessInfo.processInfo.processIdentifier
    let target = NSAppleEventDescriptor(descriptorType: typeKernelProcessID,
      bytes: &pid, length: MemoryLayout.size(ofValue: pid))
    let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
      eventID: AEEventID(kAEReopenApplication), targetDescriptor: target,
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    _ = try reopen.sendEvent(options: .noReply, timeout: 2)
    try await waitFor { self.window.isVisible }
    // A duplicate window may appear after the existing one is shown.
    try await Task.sleep(nanoseconds: 500_000_000)
    let visibleSearchWindows = NSApp.windows.filter { $0.title == AppProfile.displayName && $0.isVisible }
    try check(visibleSearchWindows.count == 1 && visibleSearchWindows.first === window,
      "Dock reopen restores the existing search window without duplicates")
    func menuItems(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(menuItems) ?? []) }
    }
    func copyKey(_ flags: NSEvent.ModifierFlags, _ character: String) -> String? {
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: character,
        charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(kVK_ANSI_C)
      ).flatMap(ResultsView.fileCommand)
    }
    try check(
      copyKey(.command, "c") == "copy" && copyKey([.command, .shift], "C") == "paths"
        && copyKey([.command, .option], "c") == "paths",
      "Command-C copies files; Command-Shift-C and Option-Command-C copy paths")
    let commands = NSApp.mainMenu.map(menuItems) ?? []
    for (key, name) in [("w", "Close Window"), ("q", "Quit"), ("h", "Hide"), (",", "Settings")] {
      try check(commands.contains { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == .command },
        "Standard Command-\(key) command is available for \(name)")
    }
  }
  private func checkGeneralPickers(_ settings: NSWindow) async throws {
    guard let delay = WorkspaceCheck.popup("搜索延迟", in: settings.contentView),
      let theme = WorkspaceCheck.popup("外观", in: settings.contentView),
      let a = WorkspaceCheck.frame(.popUpButton, "搜索延迟", in: settings),
      let b = WorkspaceCheck.frame(.popUpButton, "外观", in: settings),
      a.size == b.size, abs(a.maxX - b.maxX) <= 1, a.height >= 28
    else { throw messageError("通用设置的两个选择器未对齐或辅助名称缺失") }
    let originalDelay = delay.indexOfSelectedItem, originalTheme = theme.indexOfSelectedItem
    let newDelay = originalDelay == 3 ? 0 : 3
    let newTheme = originalTheme == 1 ? 2 : 1
    try WorkspaceCheck.select(delay, index: newDelay)
    try WorkspaceCheck.select(theme, index: newTheme)
    try await waitFor { self.model.prefs.debounce == (newDelay == 0 ? 0 : 300)
      && self.model.prefs.theme == (newTheme == 1 ? "light" : "dark") }
    try await render(settings, suffix: "general-changed")
    try WorkspaceCheck.select(theme, index: originalTheme)
    try WorkspaceCheck.select(delay, index: originalDelay)
    try check(WorkspaceCheck.frame(.popUpButton, "搜索延迟", in: settings) == a
      && WorkspaceCheck.frame(.popUpButton, "外观", in: settings) == b,
      "Settings pickers update the bound values without moving")
  }

  private func checkSettingsTabs(_ settings: NSWindow) async throws {
    let start = settings.frame.size
    var captured = Set<String>()
    let tabs = [("索引", "index"), ("共享", "sharing"), ("隐私", "privacy"), ("通用", "general"), ("索引", "index")]
    for (label, id) in tabs + tabs {
      guard let item = settings.toolbar?.items.first(where: { $0.label == label }),
        let action = item.action, NSApp.sendAction(action, to: item.target, from: item)
      else {
        throw messageError("无法操作设置顶栏的\(label)标签")
      }
      try await waitFor { model.settingsTab == id }
      for _ in 0..<8 {
        try await Task.sleep(for: .milliseconds(36))
        let size = settings.frame.size
        guard abs(size.width - start.width) <= 1, abs(size.height - start.height) <= 1 else {
          throw messageError("切换到\(label)时设置窗口从\(start)变为\(size)")
        }
      }
      if (id == "sharing" || id == "privacy"), captured.insert(id).inserted {
        try await render(settings, suffix: id)
        if id == "sharing" { try await checkProtocolControl(settings) }
      }
    }
    try check(settings.isVisible, "Native Settings toolbar switches all four panes at a stable window size")
  }

  private func checkIndexControls(in directory: URL) async throws {
    // Snapshot mode omits both status actions. Keep the live layout on the disposable fixture.
    let root = model.prefs.root, checkpoint = model.checkpointPath
    let access = model.localSearchAccess, count = model.indexedCount
    let snapshot = model.snapshotOnly, live = model.live
    let sidebar = model.sidebarVisibility
    defer {
      model.sidebarVisibility = sidebar
      model.snapshotOnly = snapshot
      model.live = live
      model.prefs.root = root
      model.checkpointPath = checkpoint
      model.localSearchAccess = access
      model.indexedCount = count
    }
    model.prefs.root = model.root
    model.checkpointPath = directory.appendingPathComponent("footer.db").path
    model.sidebarVisibility = .all
    model.snapshotOnly = false
    model.live = true
    model.indexedCount = 1_234_567
    for missing in [true, false] {
      let title = missing ? "桌面未加入索引" : "搜索范围"
      model.localSearchAccess = .init(mode: .available, folders: ["Desktop": missing ? .permission : .available])
      try await waitFor { WorkspaceCheck.frame(.button, title, in: self.window) != nil }
      try await render(window, suffix: missing ? "footer-missing" : "footer")
      guard let row = WorkspaceCheck.frame(.button, "索引设置", in: window),
        let refresh = WorkspaceCheck.frame(.button, "重新扫描", in: window),
        let scope = WorkspaceCheck.frame(.button, title, in: window)
      else { throw messageError("未找到索引设置或状态栏按钮") }
      try check(row.width >= 140 && row.height >= 40 && refresh.width >= 24 && refresh.height >= 24
        && scope.width >= 64 && scope.height >= 24 && refresh.maxX < scope.minX
        && abs(refresh.midY - scope.midY) <= 1,
        "Index row and inline status actions retain separate hit areas with \(title)")
    }
  }

  private func frames(_ id: String, in value: Any) -> [CGRect] {
    let element = value as AnyObject
    if element.accessibilityIdentifier?() == id, let frame = element.accessibilityFrame?() {
      return [frame]
    }
    return (element.accessibilityChildren?() ?? []).flatMap { frames(id, in: $0) }
  }

  private func checkProtocolControl(_ settings: NSWindow) async throws {
    func find(in view: NSView?) -> NSSegmentedControl? {
      if let bar = view as? NSSegmentedControl, bar.accessibilityLabel() == "协议" { return bar }
      return view?.subviews.lazy.compactMap { find(in: $0) }.first
    }
    guard let bar = find(in: settings.contentView) else { throw messageError("Cannot find the sharing protocol control") }
    try check(bar.trackingMode == .selectOne && bar.segmentCount == 2 && bar.selectedSegment == 0
      && bar.isEnabled && bar.bounds.width >= 190 && bar.bounds.height >= 24, "Both sharing protocols fit the native selector")
    let rect = settings.convertToScreen(bar.convert(bar.bounds, to: nil))
    guard let choose = frames("sharing-choose-folder", in: settings).first,
      let address = frames("sharing-address", in: settings).first else {
      throw messageError("Missing sharing address or download directory action")
    }
    try check(choose.width >= 44 && choose.height >= 22 && !choose.intersects(address)
      && abs(rect.maxX - choose.maxX) <= 4 && abs(rect.maxX - address.maxX) <= 4,
      "Protocol, address and directory controls share the trailing edge with separate hit targets")
    if #available(macOS 27, *) {
      try check(bar.role == .tabs, "The sharing protocol uses native tab tracking")
    }
    func track(_ from: CGFloat, _ to: CGFloat) throws {
      let events: [(NSEvent.EventType, CGFloat)]
      if #available(macOS 27, *) {
        events = [(.leftMouseDown, from), (.leftMouseDragged, 0.5), (.leftMouseDragged, to), (.leftMouseUp, to)]
      } else {
        events = [(.leftMouseDown, to), (.leftMouseUp, to)]
      }
      for (type, x) in events {
        let point = bar.convert(NSPoint(x: bar.bounds.width * x, y: bar.bounds.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: settings.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        else { throw messageError("Cannot construct a protocol selection event") }
        NSApp.postEvent(event, atStart: false)
      }
    }
    try track(0.25, 0.75)
    try await waitFor { bar.selectedSegment == 1 }
    try await render(settings, suffix: "sharing-etp")
    try check(frames("sharing-choose-folder", in: settings).first == choose,
      "Changing protocol keeps the directory action in place")
    try track(0.75, 0.25)
    try await waitFor { bar.selectedSegment == 0 }
    try check(!model.sharing.busy && !model.sharing.running,
      "Switching protocols in both directions never starts sharing")
  }

  func render(_ window: NSWindow, suffix: String) async throws {
    let path = URL(fileURLWithPath: output).deletingPathExtension()
    try await WorkspaceCheck.capture(window, path.deletingLastPathComponent(),
      path.lastPathComponent + "." + suffix, settleMS: 200)
  }
  func finish(_ error: String?) {
    completed = true
    failure = error
    if let error = error { fputs("Feature check failed: \(error)\n", stderr) }
    // Exercise SwiftUI's forwarding to the application delegate and its async
    // termination handshake, rather than closing the model before asking to quit.
    // Request quit from the run loop, like a menu action. Calling terminate from
    // a main-actor task blocks the dispatch queue needed by engine completion.
    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in NSApp.terminate(nil) }
  }
  func didFinishTermination(_ error: Error?) {
    if model.closeFinished { checks.append("Application quit waits for engine shutdown") }
    let outcome = failure ?? error?.localizedDescription ?? (completed ? nil : "Feature check interrupted")
      ?? (model.closeFinished ? nil : "Engine shutdown incomplete")
    let report: [String: Any] = ["checks": checks, "error": outcome as Any? ?? NSNull()]
    if let data = try? JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
      try? data.write(to: URL(fileURLWithPath: output))
    }
  }
}
