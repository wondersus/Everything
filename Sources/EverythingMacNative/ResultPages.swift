import Foundation

struct Row: Decodable, Equatable {
  let index: Int
  let id: UInt32
  let path: String
  let size: Int64?
  let allocated_size: Int64?
  let modified: UInt32?
  let created: UInt32?
  let is_directory: Bool
  let metadata_loaded: Bool
}

/// cn_rows returns contiguous rows at a page boundary, including a short last page.
/// Keep that storage intact. Both windows use the same bounds and eviction rules.
struct ResultPages: Sequence {
  static let length = 128
  static let capacity = 8
  // The engine queue also serves keystrokes. One cross-boundary viewport may
  // request two pages, but a burst of scrolls must not queue every past view.
  static let maxPending = 2
  private var pages: [Int: [Row]] = [:]

  init(_ first: [Row] = []) {
    if !first.isEmpty { insert(first, protecting: NSRange(location: 0, length: 0)) }
  }

  static func start(_ index: Int) -> Int { index / length * length }

  static func starts(in visible: NSRange, total: Int, lookahead: Int = 0) -> StrideTo<Int> {
    guard visible.location >= 0, visible.location < total, visible.length > 0 else {
      return stride(from: 0, to: 0, by: length)
    }
    let end = visible.location + Swift.min(visible.length, total - visible.location)
    let extra = Swift.min(Swift.max(0, lookahead), total - end)
    return stride(from: start(visible.location), to: end + extra, by: length)
  }

  func containsPage(_ start: Int) -> Bool { pages[start] != nil }
  func page(at start: Int) -> [Row]? { pages[start] }
  mutating func removeAll() { pages.removeAll() }

  /// Only use within one index during a background refresh. Incoming indexed
  /// metadata always wins. The subscript also verifies slot, file ID and path.
  mutating func reuseMetadata(_ rows: [Row], from previous: ResultPages) {
    for row in rows where !row.metadata_loaded {
      guard let old = previous[row.index], old.metadata_loaded,
        old.is_directory == row.is_directory else { continue }
      self[row.index] = old
    }
  }

  subscript(_ index: Int) -> Row? {
    get {
      guard index >= 0, let page = pages[Self.start(index)] else { return nil }
      let offset = index % Self.length
      return offset < page.count ? page[offset] : nil
    }
    set {
      // Only an existing row can receive a metadata update. A recycled index
      // or file ID does not identify the same file in another result.
      guard let newValue, newValue.index == index, let current = self[index],
        current.id == newValue.id, current.path == newValue.path else { return }
      pages[Self.start(index)]?[index % Self.length] = newValue
    }
  }

  /// Always protect the current viewport, even if a delayed request lands last.
  @discardableResult
  mutating func insert(_ page: [Row], protecting visible: NSRange) -> Bool {
    guard let start = page.first?.index, start >= 0, start % Self.length == 0,
      page.count <= Self.length,
      page.indices.allSatisfy({ page[$0].index == start + $0 }) else { return false }
    if pages.count == Self.capacity && pages[start] == nil {
      let hasViewport = visible.length > 0 && visible.location != NSNotFound && visible.location >= 0
      let lower = hasViewport ? Self.start(visible.location) : start
      let upper = hasViewport
        ? Self.start(visible.location + Swift.min(visible.length - 1, Int.max - visible.location)) : start
      var victim: Int?
      var distance = 0
      for key in pages.keys {
        let gap = Swift.max(lower - key, key - upper)
        if gap > distance { victim = key; distance = gap }
      }
      guard let victim else { return false }
      pages.removeValue(forKey: victim)
    }
    pages[start] = page
    return true
  }

  mutating func keepOnly(_ starts: Range<Int>) {
    for key in pages.keys where !starts.contains(key) {
      pages.removeValue(forKey: key)
    }
  }

  var count: Int { pages.values.reduce(0) { $0 + $1.count } }
  var values: FlattenSequence<Dictionary<Int, [Row]>.Values> { pages.values.joined() }

  func makeIterator() -> AnyIterator<(key: Int, value: Row)> {
    var iterator = values.makeIterator()
    return AnyIterator { iterator.next().map { (key: $0.index, value: $0) } }
  }
}
