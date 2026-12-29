import CNative
import Foundation

/// Exercise the shipping Swift queue and the two ABI clients against one library.
@main enum EngineProperties {
  static func pages(_ path: String, oversized: Bool = false) throws {
    var engine: OpaquePointer?
    _ = try decode(cn_engine_open(path, &engine))
    defer { cn_engine_close(engine) }
    let request = cn_request_new()!
    defer { cn_request_free(request) }
    let generation: UInt64 = 937
    let reply = try decode(cn_search(engine, request, generation, "", "", false))
    let total = reply.total!
    precondition(reply.status == "ok" && total >= 2)
    if oversized {
      let rows = try Row.readPage(engine, generation: generation, start: 0, count: 128)
      precondition(rows.count == total && rows.count == 2)
      precondition(rows.first { $0.path.hasSuffix("large.dat") }?.size == nil)
      precondition(rows.first { $0.path.hasSuffix("ordinary.dat") }?.size == 42)
      print("PASS • an unrepresentable EFU size cannot hide the rest of its page")
      return
    }
    var cases = 0
    for i in 0..<250 {
      let starts = [0, total - 1, total, total + 1, (i * 1613) % total, Int.max]
      let counts = [0, 1, 127, 128, 129, 256, 257, 1000]
      let start = i % 3 == 0 ? starts[(i / 3) % starts.count] : starts[4]
      let count = counts[i % counts.count]
      for ticket in [generation, generation - 1] {
        let json = try decode(cn_rows(engine, ticket, start, count))
        let rows = try Row.readPage(engine, generation: ticket, start: start, count: count)
        if ticket != generation {
          precondition(json.status == "stale" && rows.isEmpty)
        } else {
          precondition(json.status == "ok" && json.generation == ticket)
          precondition(rows == json.rows && rows.count == min(max(0, total - start), count, 256))
          precondition(rows.enumerated().allSatisfy { $0.element.index == start + $0.offset })
        }
        cases += 1
      }
    }
    print("PASS • \(cases) page, edge and stale requests for \(total) entries")
  }

  @MainActor static func queue(_ path: String) async throws {
    let engine = Engine()
    let _: Reply = try await withCheckedThrowingContinuation { done in
      engine.open(path) { done.resume(with: $0) }
    }
    func search(_ query: String, _ ticket: UInt64, _ row: Int) async throws -> (Reply, [Row]) {
      try await withCheckedThrowingContinuation { done in
        engine.search(query: query, directory: "", sensitive: false, generation: ticket,
                      firstRow: row) { done.resume(with: $0) }
      }
    }
    let (all, _) = try await search("", 5, 0)
    precondition(all.total! > 512)
    let (narrow, page) = try await search("报告", 6, all.total! - 1)
    precondition(narrow.total == 139 && page.first?.index == 128 && page.last?.index == 138)
    let (_, first) = try await search("", 7, 0)
    let expected = IndexSet([2, 3, 12])
    let pages = ResultPages(first)
    let gate = DispatchSemaphore(value: 0)
    var calls = 0
    let selection: Reply = try await withCheckedThrowingContinuation { done in
      engine.queue.async { gate.wait() }
      for i in 0...41 {
        engine.select(i == 41 ? expected : IndexSet(integer: i), generation: 7, in: pages) { result in
          calls += 1
          if i == 41 { done.resume(with: result) }
        }
      }
      gate.signal()
    }
    precondition(calls == 1 && selection.status == "ok")
    precondition(selection.paths == expected.map { first[$0].path })
    let (sparse, sparsePage) = try await search("sparse.raw", 8, 0)
    precondition(sparse.total == 1 && sparsePage.count == 1)
    var info = stat()
    let pending = sparsePage[0]
    precondition(!pending.metadata_loaded && pending.size == nil && pending.allocated_size == nil)
    let row: Row = await withCheckedContinuation { done in
      let read = RowMetadataOperation(row: pending) { _, result in done.resume(returning: result) }
      DispatchQueue.global(qos: .userInitiated).async { read.start() }
    }
    precondition(row.metadata_loaded && row.path == pending.path && row.id == pending.id)
    precondition(lstat(row.path, &info) == 0 && info.st_size == 1 << 30)
    precondition(row.size == Int64(info.st_size))
    precondition(row.allocated_size == Int64(info.st_blocks) * 512 && row.allocated_size! < row.size!)
    print("PASS • viewport contraction, latest of 42 queued selections and logical/allocated sparse bytes")

    let fs = FileManager.default
    let dir = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fs.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: dir) }
    let parent = dir.appendingPathComponent("temporarily-blocked")
    let checkpoint = parent.appendingPathComponent("saved.db").path
    let _: Reply = try await withCheckedThrowingContinuation { done in
      engine.perform({ try decode(cn_watch($0, false, checkpoint)) }) { done.resume(with: $0) }
    }
    // Configuring a live checkpoint can fill previously absent metadata.
    // Compare the exact same populated rows on both sides of the failed write.
    for _ in 0..<500 {
      let state: Reply = try await withCheckedThrowingContinuation { done in
        engine.perform({ try decode(cn_poll($0, 0, false)) }) { done.resume(with: $0) }
      }
      if state.metadata_indexing != true { break }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    let (current, loaded) = try await search("报告", 9, 138)
    precondition(current.total == narrow.total && loaded.map(\.id) == page.map(\.id))
    precondition(loaded.map(\.path) == page.map(\.path) && loaded.allSatisfy(\.metadata_loaded))
    try Data([1]).write(to: parent, options: .withoutOverwriting)
    let failure: Error? = await withCheckedContinuation { done in
      engine.close(save: true, completion: { done.resume(returning: $0) })
    }
    precondition(failure != nil)
    let (retry, sameRows) = try await search("报告", 10, 138)
    precondition(retry.total == narrow.total && sameRows == loaded)
    try fs.removeItem(at: parent)
    let error: Error? = await withCheckedContinuation { done in
      engine.close(save: true, completion: { done.resume(returning: $0) })
    }
    precondition(error == nil && fs.fileExists(atPath: checkpoint))
    try Self.pages(checkpoint)
    print("PASS • failed checkpoint, continued search, retry and reopen")
  }

  static func main() async throws {
    let paths = CommandLine.arguments
    precondition(paths.count == 4)
    try SearchRefreshProperties.run()
    try pages(paths[1])
    try pages(paths[2])
    try pages(paths[3], oversized: true)
    try await queue(paths[1])
  }
}
