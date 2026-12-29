import AppKit
import CNative
import Darwin
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

// The classic AppKit window uses the same saved keys without SwiftUI Observation.
enum SavedSearchSort {
  static let columns = [
    "Name": "filename", "Path": "fullPath", "Size": "logicalSize", "Modified": "mtime", "Created": "ctime",
  ]
  static let relevance = "relevance"

  static func key(in values: [String: Any]) -> String {
    guard let key = values["sortKey"] as? String else { return relevance }
    // An empty key is an explicit choice to use automatic order.
    if key.isEmpty || key == relevance || key == "size" || columns.values.contains(key) { return key }
    return relevance
  }
}

@available(macOS 14, *)
@Observable final class Preferences {
  static let directory = AppProfile.directory
  static let index = AppProfile.index
  static var snapshotIndex: String { IndexLocation.existingIndex(in: directory) }
  static let file = AppProfile.preferences.path
  static let sortColumns = SavedSearchSort.columns
  static let relevanceSortKey = SavedSearchSort.relevance
  var localSearchEnabled = true
  var compactRows = false
  var hiddenColumns = ["Created"]
  var root = "/"
  var ignores = ""
  var includes = ""
  var patterns = ""
  var shortcut: ActivationShortcut? = .standard
  var patternLines: [String] { patterns.isEmpty ? [] : patterns.components(separatedBy: "\n") }
  @ObservationIgnored var applyShortcut: (ActivationShortcut?, () throws -> Void) throws -> Void = {
    _, save in try save()
  }
  var theme = "system"
  var opaqueWorkspace = false
  var defaultFuzzy = false
  var tray = false
  var terminal = ""
  /// Search-as-you-type delay in milliseconds.
  var debounce = 0
  var terminalApplication: String {
    let path = terminal.trimmingCharacters(in: .whitespacesAndNewlines)
    return path.isEmpty ? "/System/Applications/Utilities/Terminal.app" : path
  }
  @ObservationIgnored var sortKey = SavedSearchSort.relevance
  @ObservationIgnored var sortAscending = false
  @ObservationIgnored var tableColumns: [String: Double] = [:]
  let isolated: Bool
  let storageURL: URL
  /// Why saved preferences could not be read; defaults are in use. Loading the
  /// index then saves its folders instead of rescanning with the default ones.
  @ObservationIgnored var loadError: String?
  /// False when unreadable preferences could not be set aside, so saving never
  /// overwrites them.
  @ObservationIgnored private var writable = true
  init(isolated: Bool = false, fileURL: URL? = nil) {
    self.isolated = isolated
    storageURL = fileURL ?? URL(fileURLWithPath: Self.file)
    guard !isolated else { return }
    do {
      let data = try Data(contentsOf: storageURL)
      guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw messageError("The file does not contain settings.")
      }
      apply(values)
    } catch let e as NSError
      where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError
    {
      // A new installation starts with defaults.
    } catch {
      setAside(unreadable: error)
    }
  }
  /// Keeps unreadable preferences under another name for the user, instead of
  /// replacing them with defaults on the next save.
  private func setAside(unreadable error: Error) {
    let base = storageURL.deletingPathExtension().lastPathComponent
    for attempt in 1...100 {
      let name = attempt == 1 ? "\(base) (unreadable).json" : "\(base) (unreadable \(attempt)).json"
      do {
        try FileManager.default.moveItem(
          at: storageURL, to: storageURL.deletingLastPathComponent().appendingPathComponent(name))
        loadError =
          "Cannot read preferences: \(error.localizedDescription) Defaults are in use; the unreadable file was kept as “\(name)”."
        return
      } catch let e as NSError
        where e.domain == NSCocoaErrorDomain && e.code == NSFileWriteFileExistsError
      {
        continue
      } catch { break }
    }
    writable = false
    loadError =
      "Cannot read preferences: \(error.localizedDescription) Defaults are in use, and changes are not saved until the file is fixed or removed."
  }
  func apply(_ v: [String: Any]) {
    localSearchEnabled = v["localSearchEnabled"] as? Bool ?? true
    root = v["root"] as? String ?? root
    ignores = v["ignores"] as? String ?? ignores
    includes = v["includes"] as? String ?? includes
    patterns = v["patterns"] as? String ?? patterns
    if let enabled = v["shortcutEnabled"] as? Bool {
      if enabled, let key = v["shortcutKey"] as? NSNumber,
        let modifiers = v["shortcutModifiers"] as? NSNumber
      {
        let candidate = ActivationShortcut(key: key.uint32Value, modifiers: modifiers.uint32Value)
        shortcut = candidate.isValid ? candidate : .standard
      } else {
        shortcut = enabled ? .standard : nil
      }
    }
    theme = v["theme"] as? String ?? theme
    opaqueWorkspace = v["opaqueWorkspace"] as? Bool ?? false
    defaultFuzzy = v["defaultFuzzy"] as? Bool ?? false
    tray = v["tray"] as? Bool ?? tray
    terminal = v["terminal"] as? String ?? terminal
    if let delay = v["debounce"] as? Int, [0, 35, 100, 300].contains(delay) { debounce = delay }
    let savedSort = SavedSearchSort.key(in: v)
    sortKey = savedSort == "size" ? "logicalSize" : savedSort
    sortAscending = sortKey != Self.relevanceSortKey && (v["sortAscending"] as? Bool ?? true)
    compactRows = v["compactRows"] as? Bool ?? false
    hiddenColumns = (v["hiddenColumns"] as? [String] ?? ["Created"]).filter { $0 != "Name" && Self.sortColumns[$0] != nil }
    tableColumns = v["columns"] as? [String: Double] ?? [:]
  }
  var values: [String: Any] {
    [
      "root": root, "ignores": ignores, "includes": includes,
      "theme": theme, "opaqueWorkspace": opaqueWorkspace, "tray": tray, "patterns": patterns,
      "shortcutEnabled": shortcut != nil, "shortcutKey": shortcut?.key ?? 0,
      "shortcutModifiers": shortcut?.modifiers ?? 0,
      "terminal": terminal, "debounce": debounce, "defaultFuzzy": defaultFuzzy,
      "columns": tableColumns, "compactRows": compactRows, "hiddenColumns": hiddenColumns,
      "localSearchEnabled": localSearchEnabled,
      "sortKey": sortKey, "sortAscending": sortAscending,
    ]
  }
  /// The settings that decide which folders the index holds.
  struct Scope: Equatable {
    var root: String
    var ignores: String
    var includes: String
    var patterns: String
  }
  var scope: Scope {
    get { Scope(root: root, ignores: ignores, includes: includes, patterns: patterns) }
    set {
      root = newValue.root
      ignores = newValue.ignores
      includes = newValue.includes
      patterns = newValue.patterns
    }
  }
  /// A Settings draft follows saved folders that a scan rewrote, such as `/tmp`
  /// resolved to `/private/tmp`, unless the draft was edited since; otherwise
  /// Apply & Rebuild would stay enabled and rescan on every press.
  func followSavedScope(from old: Scope, to new: Scope) {
    if scope == old { scope = new }
  }
  /// Commits the index scope from a Settings draft. Other settings apply immediately
  /// through `update`, so the draft never overwrites them.
  func commit(_ draft: Preferences) throws {
    try draft.validate()
    let previous = values
    root = draft.root
    ignores = draft.ignores
    includes = draft.includes
    patterns = draft.patterns
    do { try save() } catch {
      apply(previous)
      throw error
    }
  }
  /// Applies a General setting immediately, restoring the previous values if saving fails.
  func update(_ change: (Preferences) -> Void) throws {
    let previous = values
    let previousTheme = theme
    change(self)
    do { try save() } catch {
      apply(previous)
      throw error
    }
    if theme != previousTheme { applyAppearance() }
  }
  func setShortcut(_ value: ActivationShortcut?) throws {
    try applyShortcut(value) { try update { $0.shortcut = value } }
  }
  func applyAppearance() {
    NSApp.appearance =
      theme == "system" ? nil : NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
  }
  func save() throws {
    guard !isolated else { return }
    guard writable else {
      throw messageError("Preferences are not saved because the existing file could not be read.")
    }
    try FileManager.default.createDirectory(
      at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
      .write(to: storageURL, options: .atomic)
  }
  func restoreDefaults() {
    localSearchEnabled = true
    root = "/"
    ignores = ""
    includes = ""
    patterns = ""
    shortcut = .standard
    theme = "system"
    opaqueWorkspace = false
    defaultFuzzy = false
    tray = false
    terminal = ""
    debounce = 0
  }
  static func expand(_ value: String) -> String {
    NSString(string: value.trimmingCharacters(in: .whitespacesAndNewlines)).expandingTildeInPath
  }
  // Pure lexical normalization. Filesystem/symlink resolution belongs to the
  // cancellable Rust scan worker, never the UI thread.
  static func normalized(_ value: String) -> String {
    let path = expand(value)
    guard path.hasPrefix("/") else { return path }
    var parts: [Substring] = []
    for part in path.split(separator: "/") {
      if part == ".." {
        if !parts.isEmpty { parts.removeLast() }
      } else if part != "." {
        parts.append(part)
      }
    }
    return "/" + parts.joined(separator: "/")
  }
  static func paths(_ value: String) -> [String] {
    value.split(separator: "\n").map { normalized(String($0)) }.filter { !$0.isEmpty }
  }
  func validate() throws {
    _ = try jsonString(patternLines).withCString { try decode(cn_validate_exclusions($0)) }
    if let shortcut = shortcut, !shortcut.isValid {
      throw messageError("Use Command, Control, or Option with a non-modifier key.")
    }
    guard Self.expand(root).hasPrefix("/")
    else { throw messageError("Choose an existing absolute monitor root.") }
    guard (Self.paths(ignores) + Self.paths(includes)).allSatisfy({ $0.hasPrefix("/") }) else {
      throw messageError("Include and ignore paths must be absolute.")
    }
    let terminalPath = terminal.trimmingCharacters(in: .whitespacesAndNewlines)
    guard terminalPath.isEmpty || (terminalPath.hasPrefix("/") && terminalPath.hasSuffix(".app"))
    else { throw messageError("Choose an installed terminal application (.app).") }
    terminal = terminalPath
  }
}
func messageError(_ message: String) -> NSError {
  NSError(domain: "EverythingMacNative", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

// Keep the native Settings toolbar, but let controls own their styles instead
// of inheriting the compact in-row appearance of a grouped Form.
@available(macOS 14, *)
private struct SettingsRowStyle: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 12) {
      configuration.label.fixedSize(horizontal: true, vertical: false)
      configuration.content.frame(maxWidth: .infinity, alignment: .trailing)
    }
  }
}

@available(macOS 14, *)
struct SettingsPane<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18, content: content)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }
    .labeledContentStyle(SettingsRowStyle())
    .toggleStyle(.switch)
  }
}

@available(macOS 14, *)
struct SettingsSection<Content: View>: View {
  let title: String
  let note: String?
  let content: Content

  init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
    self.title = title
    self.note = note
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title).font(BrandType.strong).accessibilityAddTraits(.isHeader)
      GroupBox {
        ControlGlassGroup {
          VStack(alignment: .leading, spacing: 10) { content }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      if let note {
        Text(note).font(BrandType.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

@MainActor
func chooseSettingsPath(application: Bool = false, initial: String? = nil, select: @escaping (String) -> Void) {
  guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
  let panel = NSOpenPanel()
  panel.canChooseDirectories = !application
  panel.canChooseFiles = application
  if application { panel.allowedContentTypes = [.application] }
  if let initial, initial.hasPrefix("/") { panel.directoryURL = URL(fileURLWithPath: initial, isDirectory: true) }
  panel.prompt = "选择"
  panel.beginSheetModal(for: window) { response in
    if response == .OK, let path = panel.url?.path { select(path) }
  }
}

@available(macOS 14, *)
struct PreferencesView: View {
  var prefs: Preferences
  @Bindable var model: Model
  @ViewState private var loginAtStart = SMAppService.mainApp.status == .enabled
  /// Index scope edits; committed only by Apply & Rebuild.
  @ViewState private var draft: Preferences
  @ViewState private var error: String?
  init(prefs: Preferences, model: Model) {
    self.prefs = prefs
    self.model = model
    let copy = Preferences(isolated: true)
    copy.apply(prefs.values)
    _draft = State(initialValue: copy)
  }

  var body: some View {
    TabView(selection: $model.settingsTab) {
      general.tabItem { Label("通用", systemImage: "gearshape") }.tag("general")
      index.tabItem { Label("索引", systemImage: "externaldrive") }.tag("index")
      SharingView(model: model).tabItem { Label("共享", systemImage: "network") }.tag("sharing")
      privacy.tabItem { Label("隐私", systemImage: "hand.raised") }.tag("privacy")
    }
    // One scroll viewport across the panes keeps the native toolbar in place.
    .frame(width: 560, height: min(620, max(340, (NSScreen.main?.visibleFrame.height ?? 800) - 130)))
    .onAppear { draft.apply(prefs.values) }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
      if (note.object as? NSWindow)?.identifier?.rawValue == "EverythingMacSettings" { draft.apply(prefs.values) }
    }
    .onChange(of: prefs.scope) { old, new in draft.followSavedScope(from: old, to: new) }
  }

  /// Saves one General setting, reporting a failure instead of losing it silently.
  private func save(_ change: () throws -> Void) {
    do {
      try change()
      error = nil
    } catch { self.error = error.localizedDescription }
  }
  private func update(_ change: (Preferences) -> Void) {
    save { try prefs.update(change) }
  }
  private func setting<Value>(_ key: ReferenceWritableKeyPath<Preferences, Value>) -> Binding<Value> {
    Binding(get: { prefs[keyPath: key] }, set: { value in update { $0[keyPath: key] = value } })
  }
  private var shortcut: Binding<ActivationShortcut?> {
    Binding(get: { prefs.shortcut }, set: { value in
      save { try prefs.setShortcut(value) }
    })
  }
  @ViewBuilder private var errorFooter: some View {
    if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
  }

  private func option(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        if let detail { Text(detail).font(BrandType.caption).foregroundStyle(.secondary) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityLabel(Text(title))
    .accessibilityHint(Text(detail ?? ""))
  }

  private var general: some View {
    SettingsPane {
      SettingsSection("搜索与快捷键") {
        ShortcutRecorder(shortcut: shortcut, recording: $model.recordingShortcut)
        Divider()
        LabeledContent("搜索延迟") {
          Picker("搜索延迟", selection: setting(\.debounce)) {
            Text("即时").tag(0)
            Text("35 ms").tag(35)
            Text("100 ms").tag(100)
            Text("300 ms").tag(300)
          }.labelsHidden().everythingPickerStyle()
        }
        option("默认使用模糊搜索", detail: "启动和新建标签页时生效。按 ⌥⌘F 切换当前标签页。",
          isOn: setting(\.defaultFuzzy))
      }
      SettingsSection("外观与启动") {
        LabeledContent("外观") {
          Picker("外观", selection: setting(\.theme)) {
            Text("跟随系统").tag("system")
            Text("浅色").tag("light")
            Text("深色").tag("dark")
          }.labelsHidden().everythingPickerStyle()
        }
        if #available(macOS 26, *) {
          option("关闭透明效果", detail: "仅让主窗口背景不透明，保留搜索框和按钮的玻璃效果。",
            isOn: setting(\.opaqueWorkspace))
        }
        Divider()
        option("显示菜单栏图标", isOn: setting(\.tray))
        option("登录时打开 Everything", isOn: Binding(get: { loginAtStart }, set: { enabled in
          save {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginAtStart = SMAppService.mainApp.status == .enabled
            if enabled && !loginAtStart { throw messageError("请在系统设置的「登录项与扩展」中允许 Everything") }
          }
        }))
      }
      SettingsSection("终端", note: "按 F9 在终端打开所选文件夹或文件的上级目录。") {
        LabeledContent("终端应用") {
          HStack {
            Text(FileManager.default.displayName(atPath: prefs.terminalApplication))
              .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              .help(prefs.terminalApplication)
            Button("选择…") {
              chooseSettingsPath(application: true, initial: "/Applications") { path in
                update { $0.terminal = path }
              }
            }
            .everythingButtonStyle().controlSize(.large).accessibilityLabel("选择 F9 使用的终端")
            Button("重置") { update { $0.terminal = "" } }
              .everythingButtonStyle().controlSize(.large).disabled(prefs.terminal.isEmpty)
              .accessibilityLabel("恢复默认终端")
          }
        }
      }
      errorFooter
    }
  }

  private var scopeChanged: Bool { draft.scope != prefs.scope }
  private var index: some View {
    VStack(spacing: 0) {
      SettingsPane {
        SettingsSection("索引信息") {
          LabeledContent("索引文件") {
            Text(model.snapshot).lineLimit(1).truncationMode(.middle)
              .help(model.snapshot).textSelection(.enabled)
          }
          if !model.snapshotDate.isEmpty {
            LabeledContent("上次保存", value: model.snapshotDate)
          }
          LabeledContent("状态", value: model.indexStatus)
        }
        SettingsSection("索引范围", note: "每行填写一个绝对路径。包含路径可覆盖普通忽略规则，始终遵守「隐私」中的索引范围。") {
          Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
              Text("根目录")
              HStack {
                TextField("索引根目录", text: $draft.root, prompt: Text("索引根目录的绝对路径"))
                  .labelsHidden().everythingFieldStyle()
                Button("选择…") {
                  chooseSettingsPath(initial: Preferences.expand(draft.root)) { draft.root = $0 }
                }
                .everythingButtonStyle().controlSize(.large).accessibilityLabel("选择索引根目录")
              }
            }
            GridRow {
              Text("忽略路径")
              TextEditor(text: $draft.ignores).font(BrandType.body).everythingEditorStyle()
                .frame(height: 62).accessibilityLabel("忽略路径")
            }
            GridRow {
              Text("包含路径")
              TextEditor(text: $draft.includes).font(BrandType.body).everythingEditorStyle()
                .frame(height: 62).accessibilityLabel("包含路径")
            }
          }
        }
        SettingsSection("排除规则") {
          TextEditor(text: $draft.patterns).font(BrandType.body).everythingEditorStyle()
            .frame(height: 62).accessibilityLabel("排除规则")
          HStack {
            Text("每行一个名称或通配规则，也适用于包含路径。")
              .font(BrandType.caption).foregroundStyle(.secondary)
            Spacer()
            Button("添加 node_modules") {
              draft.patterns +=
                (draft.patterns.isEmpty || draft.patterns.hasSuffix("\n") ? "" : "\n")
                + "node_modules"
            }
            .everythingButtonStyle().controlSize(.small)
            .disabled(draft.patternLines.contains("node_modules"))
          }
        }
        errorFooter
      }
      Divider()
      HStack {
        Button("恢复默认值") {
          draft.root = "/"
          draft.ignores = ""
          draft.includes = ""
          draft.patterns = ""
        }.everythingButtonStyle()
        Spacer()
        if model.scanning {
          Text("请先完成或取消当前扫描。").font(BrandType.caption).foregroundStyle(.secondary)
        } else if !scopeChanged && model.savedScopeNotApplied {
          Text("这些目录仍待扫描。").font(BrandType.caption).foregroundStyle(.secondary)
        }
        Button("还原") { draft.apply(prefs.values) }.everythingButtonStyle().disabled(!scopeChanged)
        Button(model.snapshotOnly ? "应用" : "应用并重建") {
          do {
            try model.savePreferences(draft)
            error = nil
          } catch { self.error = error.localizedDescription }
        }
        .everythingButtonStyle(prominent: true)
        .keyboardShortcut(.defaultAction)
        .disabled(model.scanning || !model.scopeNeedsApply(draft))
      }
      .padding(.horizontal, 20).padding(.vertical, 12)
    }
  }

  private var privacy: some View {
    let guide = DiskAccessGuide.current
    return SettingsPane {
      SettingsSection("搜索范围", note: "默认包含「应用程序」。完全磁盘访问可加入可读的个人文件夹和本地磁盘，重新打开后生效。") {
        HStack {
          Text(localSearchStatus)
          Spacer()
          if prefs.localSearchEnabled {
            Button(guide.requiresRowClick ? "打开隐私与安全…" : "打开完全磁盘访问设置…") {
              guide.openSystemSettings()
            }.everythingButtonStyle()
          }
        }
        if prefs.localSearchEnabled && guide.requiresRowClick {
          Text(guide.path).font(BrandType.caption).foregroundStyle(.secondary)
        }
      }
      SettingsSection("个人文件夹", note: "更改自动索引选项后请重新打开 Everything。自定义根目录与忽略规则可在「索引」中调整。") {
        option("自动索引本机个人文件夹与已挂载磁盘", isOn: setting(\.localSearchEnabled))
        if let access = model.localSearchAccess {
          Divider()
          ForEach(PersonalFolder.allCases) { folder in
            LabeledContent {
              HStack(spacing: 8) {
                Text(folderStatus(access.folders[folder.key])).foregroundStyle(.secondary)
                if prefs.localSearchEnabled && model.folderNeedsAccess(folder) {
                  Button("授权\(folder.title)…") { model.requestFolderAccess(folder) }
                    .everythingButtonStyle().disabled(!model.canRequestFolderAccess)
                }
              }
            } label: {
              Label(folder.title, systemImage: folder.symbol)
            }
            .frame(minHeight: 26)
          }
        }
        if let failure = model.folderAccessError {
          Text(failure).foregroundStyle(.secondary)
        }
        errorFooter
      }
      SettingsSection("隐私边界") {
        Text("可以搜索个人文件夹里的普通文件。跳过应用包内部、音乐和电视等 App 管理的资料、照片图库、用户资源库和 iCloud 目录。")
      }
    }
  }

  private var localSearchStatus: String {
    guard let access = model.localSearchAccess else { return "正在确认权限" }
    let enabledAtLaunch = access.mode != .off
    if enabledAtLaunch != prefs.localSearchEnabled { return "重新打开后生效" }
    switch access.mode {
    case .available: return "已开放本机扩展范围"
    case .off: return "普通本地目录"
    default: return "普通本地目录 · 待系统授权"
    }
  }

  private func folderStatus(_ state: LocalSearchAccess.State?) -> String {
    switch state {
    case .available: "允许索引"
    case .permission: "待系统授权"
    case .off: "已关闭"
    case .redirected: "已重定向"
    case .missing: "目录不存在"
    case .unreadable: "目录不可读"
    case nil: "正在确认"
    }
  }

}
