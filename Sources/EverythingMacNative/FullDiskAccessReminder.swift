import AppKit
import CNative
import Combine

enum FullDiskAccessStatus: Int32 {
  case unknown = -1
  case denied = 0
  case granted = 1
}

struct DiskAccessGuide {
  static let current: Self = {
    let system = ProcessInfo.processInfo.operatingSystemVersion
    return Self(majorVersion: system.majorVersion, minorVersion: system.minorVersion)
  }()

  let majorVersion: Int
  var minorVersion: Int = 0
  var requiresRowClick: Bool { majorVersion > 27 || (majorVersion == 27 && minorVersion >= 3) }
  var settingsName: String { majorVersion < 13 ? "系统偏好设置" : "系统设置" }
  var path: String {
    if requiresRowClick { return "打开「隐私与安全」后，再点「完全磁盘访问权限」这一行。" }
    return majorVersion < 13 ? "安全性与隐私 → 隐私 → 完全磁盘访问权限" : "隐私与安全性 → 完全磁盘访问权限"
  }
  // On macOS 27.3 the anchor scrolls to the row. It no longer opens the list.
  var settingsPane: String {
    requiresRowClick ? "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
      : "x-apple.systempreferences:com.apple.preference.security"
  }
  @MainActor func openSystemSettings(open: (URL) -> Bool = NSWorkspace.shared.open) {
    for address in [settingsPane + "?Privacy_AllFiles", settingsPane] {
      if let url = URL(string: address), open(url) { return }
    }
    if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
      _ = open(app)
    }
  }
  var enable: String {
    let action = majorVersion < 13 ? "点左下角的锁解锁，勾选 \(AppProfile.displayName)。" : "开启 \(AppProfile.displayName) 旁的开关。"
    return action + "找不到时，点「＋」从「应用程序」添加。"
  }
  var folderAccess: String {
    majorVersion < 14 || CommandLine.arguments.contains("--classic-ui") ? "窗口底部的「搜索范围…」" : "「设置 → 隐私」"
  }
}

@MainActor
final class FullDiskAccessReminder: NSObject, ObservableObject {
  @Published private(set) var needsAttention = false
  private weak var window: NSWindow?
  private weak var reminderSheet: NSWindow?
  private let probe: @Sendable () -> FullDiskAccessStatus
  private let openSettings: @MainActor @Sendable (URL) -> Bool
  private let marker: URL
  private let guide: DiskAccessGuide
  private var firstLaunch = false
  private var requestedByUser = false
  private var checking = false
  private var checkAgain = false
  private var status: FullDiskAccessStatus?

  nonisolated init(
    profile: URL = URL(fileURLWithPath: AppProfile.directory, isDirectory: true),
    guide: DiskAccessGuide = .current,
    probe: @escaping @Sendable () -> FullDiskAccessStatus = {
      FullDiskAccessStatus(rawValue: cn_full_disk_access_status()) ?? .unknown
    },
    openSettings: @escaping @MainActor @Sendable (URL) -> Bool = { NSWorkspace.shared.open($0) }
  ) {
    self.probe = probe
    self.openSettings = openSettings
    self.guide = guide
    // The legacy marker was also written for a probe result, without showing any UI.
    marker = profile.appendingPathComponent("full-disk-onboarding-v2")
    super.init()
  }

  func start(in window: NSWindow) {
    guard self.window !== window else { return }
    let center = NotificationCenter.default
    center.removeObserver(self)
    self.window = window
    firstLaunch = !FileManager.default.fileExists(atPath: marker.path)
    center.addObserver(self, selector: #selector(applicationActivated(_:)),
                       name: NSApplication.didBecomeActiveNotification, object: NSApp)
    for event in [NSWindow.didBecomeKeyNotification, NSWindow.didEndSheetNotification,
                  NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
      center.addObserver(self, selector: #selector(windowChanged(_:)), name: event, object: window)
    }
    refresh()
    // Give a fast probe a chance to tailor the primary button. A stalled probe cannot block onboarding.
    if firstLaunch {
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
        guard let self, self.status == nil else { return }
        self.status = .unknown
        self.showIfReady()
      }
    }
  }

  @objc private func applicationActivated(_ notification: Notification) {
    refresh()
    schedulePresentation()
  }

  @objc private func windowChanged(_ notification: Notification) { schedulePresentation() }

  private func schedulePresentation() {
    guard firstLaunch || requestedByUser else { return }
    // AppKit can deliver didEndSheet before the parent is key again.
    DispatchQueue.main.async { [weak self] in self?.showIfReady() }
  }

  func refresh() {
    guard window != nil else { return }
    checkAgain = true
    guard !checking else { return }
    checking = true
    let read = probe
    Task { [self] in
      var result: FullDiskAccessStatus
      repeat {
        checkAgain = false
        result = await Task.detached(priority: .utility, operation: read).value
      } while checkAgain
      checking = false
      status = result
      if needsAttention != (result != .granted) { needsAttention = result != .granted }
      showIfReady()
    }
  }

  func present() {
    guard reminderSheet == nil else { return }
    requestedByUser = true
    showIfReady()
  }

  private func showIfReady() {
    guard (firstLaunch && status != nil) || requestedByUser,
          let window, window.isVisible, !window.isMiniaturized, window.isKeyWindow, NSApp.isActive,
          window.attachedSheet == nil, reminderSheet == nil else { return }
    let welcome = firstLaunch
    firstLaunch = false
    requestedByUser = false
    let canSearch = status == .granted
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = welcome ? "欢迎使用 \(AppProfile.displayName)" : "完全磁盘访问指南"
    if canSearch {
      alert.informativeText = "如果已开启完全磁盘访问权限，就可以直接搜索。想确认搜索范围，可按下面的步骤检查。"
    } else if welcome {
      alert.informativeText = "开启完全磁盘访问权限，可扩大本地搜索范围。选「稍后」也能搜索当前可读的文件。"
    } else {
      alert.informativeText = "尚未确认完全磁盘访问权限。若开关已打开，重启应用后仍有感叹号，请在权限列表中选中 \(AppProfile.displayName)，点「−」移除，再点「＋」从「应用程序」重新添加。"
    }
    alert.accessoryView = instructions()
    let settings = "打开" + guide.settingsName
    alert.addButton(withTitle: canSearch ? "开始搜索" : settings)
    alert.addButton(withTitle: canSearch ? settings : "稍后")
    if !canSearch { alert.buttons[1].keyEquivalent = "\u{1b}" }
    let settingsResponse: NSApplication.ModalResponse = canSearch ? .alertSecondButtonReturn : .alertFirstButtonReturn
    reminderSheet = alert.window
    alert.beginSheetModal(for: window) { [weak self] response in
      guard let self else { return }
      self.reminderSheet = nil
      guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
      if welcome { self.recordChoice() }
      if response == settingsResponse { self.guide.openSystemSettings(open: self.openSettings) }
    }
  }

  private func instructions() -> NSView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    let width: CGFloat = 326
    func label(_ text: String, width: CGFloat) -> NSTextField {
      let field = NSTextField(wrappingLabelWithString: text)
      field.preferredMaxLayoutWidth = width
      field.widthAnchor.constraint(equalToConstant: width).isActive = true
      return field
    }
    let steps = [guide.path, guide.enable, "退出并重新打开 \(AppProfile.displayName)，更新搜索范围。"]
    for (index, step) in steps.enumerated() {
      let number = NSTextField(labelWithString: String(index + 1))
      number.font = .systemFont(ofSize: 13, weight: .semibold)
      number.textColor = .controlAccentColor
      number.alignment = .center
      number.widthAnchor.constraint(equalToConstant: 16).isActive = true
      let row = NSStackView(views: [number, label(step, width: width - 22)])
      row.spacing = 6
      row.alignment = .firstBaseline
      stack.addArrangedSubview(row)
    }
    let separator = NSBox()
    separator.boxType = .separator
    separator.widthAnchor.constraint(equalToConstant: width).isActive = true
    stack.addArrangedSubview(separator)
    let footnote = label("也可在" + guide.folderAccess + "单独加入桌面、文稿、下载、影片、音乐或图片。音乐资料库、照片图库和 iCloud 仍会跳过。", width: width)
    footnote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    footnote.textColor = .secondaryLabelColor
    stack.addArrangedSubview(footnote)
    stack.frame.size = stack.fittingSize
    return stack
  }

  private func recordChoice() {
    do {
      try Data().write(to: marker, options: .atomic)
    } catch {
      Log.app.error("Could not save first-launch permission reminder: \(error.localizedDescription, privacy: .public)")
    }
  }
}
