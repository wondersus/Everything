import AppKit

@available(macOS 14, *)
extension AppDelegate {
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    route(url)
  }
  func route(_ url: URL) {
    if !model.ready && (window == nil || model.scanning || model.loading) {
      pendingURL = url
      openSearchScene?()
      return
    }
    showWindow()
    if url.isFileURL {
      if url.pathExtension.lowercased() == "efu" { model.openSnapshot(url) }
      return
    }
    guard ["everything", "wanxun"].contains(url.scheme ?? ""), url.host == "search",
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
    let query = items.first(where: { $0.name == "q" })?.value ?? ""
    let folder = items.first(where: { $0.name == "folder" })?.value ?? ""
    model.restoreSearch(SearchState(query: query, directory: folder, sensitive: false))
  }
  @objc func searchFromFinder(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
    let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    guard let first = files.first else { return }
    let dir = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? first : first.deletingLastPathComponent()
    var c = URLComponents()
    c.scheme = "everything"; c.host = "search"
    c.queryItems = [URLQueryItem(name: "folder", value: Model.quoted(dir.path))]
    if let url = c.url { route(url) }
  }
}
