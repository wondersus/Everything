import AppKit
import CNative
import Combine

enum FullDiskAccessStatus: Int32 {
  case unknown = -1
  case denied = 0
  case granted = 1
}

@MainActor
final class FullDiskAccessReminder: NSObject, ObservableObject {
  @Published private(set) var needsAttention = false
  private weak var window: NSWindow?
  private weak var reminderSheet: NSWindow?
  private let probe: @Sendable () -> FullDiskAccessStatus
  private let openSettings: @MainActor @Sendable () -> Void
  private let marker: URL
  private var firstLaunch: Bool
  private var requestedByUser = false
  private var checking = false
  private var checkAgain = false

  /// Capture the profile state before either window implementation writes preferences.
  nonisolated init(
    profile: URL = URL(fileURLWithPath: AppProfile.directory, isDirectory: true),
    probe: @escaping @Sendable () -> FullDiskAccessStatus = {
      FullDiskAccessStatus(rawValue: cn_full_disk_access_status()) ?? .unknown
    },
    openSettings: @escaping @MainActor @Sendable () -> Void = { FullDiskAccessReminder.openSystemSettings() }
  ) {
    self.probe = probe
    self.openSettings = openSettings
    marker = profile.appendingPathComponent("full-disk-reminder-seen")
    let existing = ["preferences.json", IndexLocation.filename, IndexLocation.legacyFilename]
    firstLaunch = !FileManager.default.fileExists(atPath: marker.path)
      && !existing.contains { FileManager.default.fileExists(atPath: profile.appendingPathComponent($0).path) }
    super.init()
  }

  nonisolated static func openSystemSettings() {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
  }

  func start(in window: NSWindow) {
    guard self.window !== window else { return }
    let center = NotificationCenter.default
    center.removeObserver(self)
    self.window = window
    center.addObserver(self, selector: #selector(applicationActivated(_:)),
                       name: NSApplication.didBecomeActiveNotification, object: NSApp)
    center.addObserver(self, selector: #selector(windowChanged(_:)),
                       name: NSWindow.didBecomeKeyNotification, object: window)
    center.addObserver(self, selector: #selector(windowChanged(_:)),
                       name: NSWindow.didEndSheetNotification, object: window)
    refresh()
  }

  @objc private func applicationActivated(_ notification: Notification) { refresh() }
  @objc private func windowChanged(_ notification: Notification) { showIfReady() }

  func refresh() {
    guard window != nil else { return }
    checkAgain = true
    guard !checking else { return }
    checking = true
    let read = probe
    Task { [self] in
      // A foreground transition during the read invalidates its result.
      var status: FullDiskAccessStatus
      repeat {
        checkAgain = false
        status = await Task.detached(priority: .utility, operation: read).value
      } while checkAgain
      checking = false
      // Older systems and relocated homes can return an inconclusive probe.
      // The reminder offers setup help until access is confirmed.
      let offerHelp = status != .granted
      if needsAttention != offerHelp { needsAttention = offerHelp }
      if status == .granted {
        recordFirstLaunch()
        if let window, let sheet = reminderSheet, window.attachedSheet === sheet {
          window.endSheet(sheet, returnCode: .abort)
        }
      }
      if !offerHelp { requestedByUser = false }
      showIfReady()
    }
  }

  func present() {
    guard needsAttention, reminderSheet == nil else { return }
    requestedByUser = true
    showIfReady()
  }

  private func showIfReady() {
    guard needsAttention, firstLaunch || requestedByUser, !checking,
          let window, window.isVisible, window.isKeyWindow, NSApp.isActive,
          window.attachedSheet == nil, reminderSheet == nil else { return }
    requestedByUser = false
    recordFirstLaunch()
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = "要扩大本机搜索范围吗？"
    alert.informativeText = "在系统设置的“完全磁盘访问权限”中打开 Everything，然后重新打开应用。应用会按你的搜索范围设置建立索引，并继续跳过音乐、照片图库和 iCloud。需要时可点左上角的感叹号再次查看。"
    alert.addButton(withTitle: "打开系统设置")
    alert.addButton(withTitle: "稍后").keyEquivalent = "\u{1b}"
    reminderSheet = alert.window
    alert.beginSheetModal(for: window) { [weak self] response in
      self?.reminderSheet = nil
      if response == .alertFirstButtonReturn { self?.openSettings() }
    }
  }

  private func recordFirstLaunch() {
    guard firstLaunch else { return }
    firstLaunch = false
    do {
      try Data().write(to: marker, options: .atomic)
    } catch {
      Log.app.error("Could not save first-launch permission reminder: \(error.localizedDescription, privacy: .public)")
    }
  }
}
