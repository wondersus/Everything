import CNative
import Foundation

struct SearchState: Codable, Equatable, Hashable {
  static let fuzzy = UInt8(CN_MATCH_FUZZY)
  static func quoted(_ s: String) -> String {
    "\""
      + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      + "\""
  }
  static func setting(_ bit: UInt8, enabled: Bool, in flags: UInt8) -> UInt8 {
    let exclusive: UInt8 = 1 | 2 | 4 // whole path, whole word, regex
    let remove = bit == fuzzy ? exclusive : (bit & exclusive != 0 ? fuzzy : 0)
    return enabled ? (flags & ~remove) | bit : flags & ~bit
  }
  // A metadata-only event cannot change a literal name query. Leave the filter
  // vocabulary to the parser: macros, properties and compound filters all use ":".
  static func dependsOnMetadata(query: String, directory: String, collection: FileCollection, sortKey: String) -> Bool {
    collection == .recent || query.contains(":") || directory.contains(":")
      || !["", "filename", "fullPath", SavedSearchSort.relevance].contains(sortKey)
  }

  // Ordinary edits should reorder results promptly. Only the bulk backfill of
  // missing attributes needs the longer interval, even if it ran at startup.
  static func refreshDue(after elapsed: TimeInterval, backfilling: Bool = false) -> Bool {
    elapsed >= (backfilling ? 10 : 1)
  }

  static func initial(fuzzy enabled: Bool) -> Self {
    Self(query: "", directory: "", sensitive: false, flags: enabled ? fuzzy : nil)
  }
  var query: String
  var directory: String
  var sensitive: Bool
  var collectionID: String? = nil
  var flags: UInt8? = nil
  var isEmpty: Bool {
    query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && directory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && collectionID == nil
  }
  var detail: String {
    [query, directory.isEmpty ? "" : "文件夹：\(directory)", sensitive ? "区分大小写" : "",
     (flags ?? 0) & Self.fuzzy != 0 ? "模糊搜索" : ""]
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }
}

enum FileCollection: String, CaseIterable, Identifiable {
  case all, recent, folders, documents, images, media, audio, archives, code, apps
  var id: Self { self }
  var title: String {
    switch self {
    case .all: "全部文件"
    case .recent: "近期修改"
    case .folders: "文件夹"
    case .documents: "文稿"
    case .images: "图像"
    case .media: "视频"
    case .audio: "音频"
    case .archives: "压缩包"
    case .code: "源代码"
    case .apps: "应用程序"
    }
  }
  var symbol: String {
    switch self {
    case .all: "square.stack.3d.up"
    case .recent: "clock"
    case .folders: "folder"
    case .documents: "doc.text"
    case .images: "photo"
    case .media: "film"
    case .audio: "waveform"
    case .archives: "archivebox"
    case .code: "chevron.left.forwardslash.chevron.right"
    case .apps: "app.dashed"
    }
  }
  var query: String {
    switch self {
    case .all: ""
    case .recent: "dm:pastweek"
    case .folders: "folder:"
    case .documents: "doc:"
    case .images: "pic:"
    case .media: "video:"
    case .audio: "audio:"
    case .archives: "zip:"
    case .code: "type:code"
    case .apps: "ext:app"
    }
  }
}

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
