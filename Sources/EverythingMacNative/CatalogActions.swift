import AppKit
import CNative
import UniformTypeIdentifiers

@available(macOS 14, *)
extension Model {
  var offlineCatalog: Bool {
    snapshotOnly && URL(fileURLWithPath: snapshot).pathExtension.lowercased() == "efu"
  }

  func exportResults() {
    guard ready, !loading, !searching else { return }
    let panel = NSSavePanel()
    panel.title = "导出搜索结果"
    let formats = ["efu", "csv", "json", "txt", "m3u"]
    let picker = NSPopUpButton()
    picker.addItems(withTitles: ["Everything 文件清单 (.efu)", "CSV 表格 (.csv)", "JSON (.json)", "路径列表 (.txt)", "播放列表 (.m3u)"])
    panel.accessoryView = picker
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = "搜索结果"
    guard panel.runModal() == .OK, var url = panel.url else { return }
    let format = formats[picker.indexOfSelectedItem]
    if url.pathExtension.isEmpty { url.appendPathExtension(format) }
    // Adding an extension after the panel returns can address a different existing file.
    if url != panel.url && FileManager.default.fileExists(atPath: url.path) {
      let alert = NSAlert()
      alert.messageText = "替换「\(url.lastPathComponent)」？"
      alert.addButton(withTitle: "替换"); alert.addButton(withTitle: "取消")
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    let ticket = displayedGeneration, path = url.path
    engine.perform({ handle in try decode(cn_export_results(handle, ticket, path, format)) }) { [weak self] result in
      if case .failure(let e) = result { self?.error = e.localizedDescription }
    }
  }
  func openSnapshot(_ url: URL) {
    guard !loading, !scanning, !closed else { return }
    let previous = ready ? LoadedIndex(snapshot: snapshot, snapshotDate: snapshotDate, snapshotOnly: snapshotOnly,
      live: live, rescanNeeded: rescanNeeded, automaticRescanPaused: automaticRescanPaused) : nil
    snapshotOnly = true
    live = false
    timer?.invalidate()
    snapshot = url.path
    load(restoringOnFailure: previous)
  }
  func restoreLocalIndex() {
    guard snapshotOnly, !prefs.isolated, !scanning, !loading else { return }
    snapshot = Preferences.index
    snapshotOnly = false
    live = true
    if FileManager.default.fileExists(atPath: snapshot) { load() }
    else { scan(reason: "打开本机索引") }
  }
}
