// swiftc -O Sources/EverythingMacNative/ResultPages.swift Tests/ResultPagesProperties.swift -o "$TMPDIR/pages"
import Foundation

/// Deterministic, replayable properties over the app's actual page container.
@main enum ResultPagesProperties {
  struct Generator {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
      state = state &* 6364136223846793005 &+ 1442695040888963407
      return Int((state >> 32) % UInt64(bound))
    }
  }

  static func row(_ index: Int, id: UInt32? = nil, path: String? = nil, size: Int64? = nil, directory: Bool = false) -> Row {
    Row(index: index, id: id ?? UInt32(index), path: path ?? "/Fixture/文件-\(index)",
      size: size, allocated_size: nil, modified: nil, created: nil, is_directory: directory, metadata_loaded: size != nil)
  }

  static func main() {
    let length = ResultPages.length
    let limit = ResultPages.capacity
    let total = 40 * length + 3
    let all = (0..<total).map { row($0) }
    let pages = stride(from: 0, to: total, by: length).map { Array(all[$0..<min($0 + length, total)]) }
    var rng = Generator(state: 0xE114)
    var cache = ResultPages()
    for _ in 0..<5000 {
      let count = rng.next(total + 1)
      let start = rng.next(total + 1)
      let size = rng.next(length * 3)
      let extra = rng.next(2 * length)
      let visible = NSRange(location: start, length: size)
      let expected = Set((start..<max(start, min(start + size + extra, count))).map { $0 / length * length })
      let actual = Array(ResultPages.starts(in: visible, total: count, lookahead: extra))
      precondition(actual == (size > 0 ? expected.sorted() : []))
      let pinned = ResultPages.starts(in: visible, total: total).filter { cache.containsPage($0) }
      let next = rng.next(pages.count)
      let page = pages[next]
      precondition(cache.insert(page, protecting: visible))
      precondition(cache.count <= length * limit)
      for key in pinned { precondition(cache.containsPage(key)) }
      let index = next * length + rng.next(page.count)
      precondition(cache[index] == all[index])
      let snapshot = cache
      cache[index] = row(index, id: UInt32(index) + 1, size: 42)
      cache[index] = row(index, path: "/Fixture/replaced", size: 42)
      precondition(cache[index] == all[index])
      cache[index] = row(index, size: 32)
      precondition(cache[index]?.size == 32 && snapshot[index] == all[index])
      if rng.next(13) == 0 {
        cache.keepOnly(ResultPages.start(start)..<(start + size))
        precondition(cache.values.allSatisfy { ResultPages.start($0.index) < start + size && $0.index >= ResultPages.start(start) })
      }
    }
    cache.removeAll()
    let pinned = NSRange(location: 0, length: limit * length)
    for page in pages.prefix(limit) { precondition(cache.insert(page, protecting: pinned)) }
    precondition(!cache.insert(pages[limit], protecting: pinned))
    precondition(cache.count == pinned.length)
    precondition(cache.sorted(by: { $0.key < $1.key }).map(\.value) == Array(all.prefix(pinned.length)))
    precondition(!cache.insert([row(0), row(2)], protecting: pinned))
    precondition(cache[-1] == nil && cache[pinned.length] == nil && cache[0] == all[0])
    precondition(Array(ResultPages.starts(in: .init(location: NSNotFound, length: 1), total: total)).isEmpty)
    let tail = ResultPages(pages.last!)
    precondition(tail[total-1] == all[total-1] && tail[total] == nil)
    let old = ResultPages((0..<5).map { row($0, size: 42) })
    let fresh = [row(0), row(1, size: 111), row(2, path: "/a"), row(3, id: 2001), row(4, directory: true)]
    var next = ResultPages(fresh)
    next.reuseMetadata(fresh, from: old)
    precondition(next[0] == old[0])
    for index in 1..<fresh.count { precondition(next[index] == fresh[index]) }
    print("PASS • 5,000 seeded result page transitions, pinned rows, stale metadata and short tail")
  }
}
