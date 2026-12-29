import CNative
import Darwin
import Foundation

extension Row {
  /// One synchronous borrow per row. Only the owned Swift strings cross queues.
  static func readPage(_ engine: OpaquePointer?, generation: UInt64, start: Int, count: Int) throws -> [Row] {
    guard start >= 0, count > 0 else { return [] }
    var rows: [Row] = []
    rows.reserveCapacity(min(count, 256))
    let buffer = withUnsafeMutablePointer(to: &rows) { storage in
      cn_visit_rows(engine, generation, start, count, storage) { context, view in
        guard let context, let value = view?.pointee else { return }
        let bytes = UnsafeBufferPointer(start: value.path, count: value.path_len)
        context.assumingMemoryBound(to: [Row].self).pointee.append(
          Row(index: value.index, id: value.id, path: String(decoding: bytes, as: UTF8.self),
              size: value.has_size ? value.size : nil,
              allocated_size: value.has_allocated_size ? value.allocated_size : nil,
              modified: value.modified == 0 ? nil : value.modified,
              created: value.created == 0 ? nil : value.created,
              is_directory: value.is_directory, metadata_loaded: value.metadata_loaded))
      }
    }
    let reply = try decode(buffer)
    if reply.status == "stale" { return [] }
    guard reply.status == "ok", reply.generation == generation, reply.total == rows.count else {
      throw messageError("返回的结果页与当前搜索不匹配。")
    }
    return rows
  }
}

// Filesystem calls can be slow on cold, cloud-backed or external paths. They must
// never occupy the serial search/page queue or delay a filename becoming visible.
final class RowMetadataOperation: Operation, @unchecked Sendable {
  let row: Row
  let completion: (RowMetadataOperation, Row) -> Void

  init(row: Row, completion: @escaping (RowMetadataOperation, Row) -> Void) {
    self.row = row
    self.completion = completion
  }

  override func main() {
    guard !isCancelled else { return }
    // One lstat supplies every column; like attributesOfItem, it does not follow symlinks.
    var info = stat()
    let found = lstat(row.path, &info) == 0
    func timestamp(_ seconds: Int) -> UInt32? {
      found && seconds > 0 && seconds <= Int(UInt32.max) ? UInt32(seconds) : nil
    }
    let result = Row(
      index: row.index, id: row.id, path: row.path,
      size: found ? Int64(info.st_size) : nil,
      allocated_size: found ? Int64(info.st_blocks) * 512 : nil,
      modified: timestamp(info.st_mtimespec.tv_sec), created: timestamp(info.st_birthtimespec.tv_sec),
      is_directory: found ? (info.st_mode & S_IFMT) == S_IFDIR : row.is_directory,
      metadata_loaded: true)
    guard !isCancelled else { return }
    DispatchQueue.main.async { self.completion(self, result) }
  }
}
