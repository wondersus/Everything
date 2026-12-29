import CNative
import Foundation

struct FileEvent: Decodable {
  private static let actionNames: [Substring: String] = [
    "ItemCreated": "新建", "ItemRemoved": "删除", "ItemRenamed": "重命名", "ItemModified": "修改",
  ]
  let path: String
  let flags: String
  let action: String
  let time: Double
  let name: String
  let folder: String
  enum CodingKeys: String, CodingKey { case path, flags, time }
  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    path = try values.decode(String.self, forKey: .path)
    flags = try values.decode(String.self, forKey: .flags)
    let actions = flags.split { !$0.isLetter }.compactMap { Self.actionNames[$0] }
    action = actions.isEmpty ? flags : actions.joined(separator: "、")
    time = try values.decode(Double.self, forKey: .time)
    // String-only parsing, computed once per event rather than per table render.
    name = (path as NSString).lastPathComponent
    folder = (path as NSString).deletingLastPathComponent
  }
}

func jsonString<T: Encodable>(_ value: T) -> String {
  String(data: (try? JSONEncoder().encode(value)) ?? Data("null".utf8), encoding: .utf8)!
}

func messageError(_ message: String) -> NSError {
  NSError(domain: "EverythingMacNative", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

struct LocalSearchAccess: Decodable {
  enum State: String, Decodable {
    case available, off, permission, redirected, unreadable, missing
  }

  let mode: State
  let folders: [String: State]
}

struct Reply: Decodable {
  let status: String
  let error: String?
  let total: Int?
  let generation: UInt64?
  let load_ms: Double?
  let search_ms: Double?
  let search_and_sort_ms: Double?
  let rows: [Row]?
  let root: String?
  let ignores: [String]?
  let includes: [String]?
  let exclusion_patterns: [String]?
  let privacy_expanded: Bool?
  let scope_updating: Bool?
  let scope_published: Bool?
  let local_search: LocalSearchAccess?
  let changed: Bool?
  let needs_rescan: Bool?
  let metadata_changed: Bool?
  let watcher_stopped: Bool?
  let metadata_indexing: Bool?
  let walking: Bool?
  let applying: Bool?
  let processed_events: UInt64?
  let events: [FileEvent]?
  let paths: [String]?
  let highlights: [String]?
  let fuzzy_terms: [String]?
  let selection_count: Int?
  let ranges: [[Int]]?
}

enum OpenIndexError: LocalizedError {
  case checkpoint(Error)
  case permission(Error)
  case open(Error)
  var errorDescription: String? {
    switch self {
    case .checkpoint(let error): return error.localizedDescription
    case .permission(let error): return error.localizedDescription
    case .open(let error): return error.localizedDescription
    }
  }
}

func decode(_ buffer: CNBuffer) throws -> Reply {
  defer { cn_buffer_free(buffer) }
  let reply = try JSONDecoder().decode(
    Reply.self, from: Data(bytes: buffer.data!, count: buffer.len))
  if reply.status == "error" {
    throw NSError(
      domain: "EverythingMacNative", code: 1,
      userInfo: [NSLocalizedDescriptionKey: reply.error ?? "Unknown engine error"])
  }
  return reply
}

// All handle access, including destruction, belongs to this serial queue.
final class Engine {
  let queue = DispatchQueue(label: "everything.mac.engine", qos: .userInitiated)
  // Scans build a separate index, so the current one stays searchable meanwhile.
  private let scanQueue = DispatchQueue(label: "everything.mac.scan", qos: .userInitiated)
  private var appliedSort: String?
  private var appliedOmissions: [String]?
  private var lastVisibleCheck: TimeInterval?
  private var handle: OpaquePointer? {
    didSet {
      appliedSort = nil
      appliedOmissions = nil
      lastVisibleCheck = nil
      cn_ipc_bind(handle)
    }
  }
  func configureLocalSearch(_ enabled: Bool, granted: UInt8 = 0, completion: @escaping (LocalSearchAccess?) -> Void) {
    queue.async {
      let access = (try? decode(cn_configure_local_folders_with_grants(enabled, granted)))?.local_search
      DispatchQueue.main.async { completion(access) }
    }
  }
  func perform(
    _ operation: @escaping (OpaquePointer?) throws -> Reply,
    completion: @escaping (Result<Reply, Error>) -> Void
  ) {
    queue.async {
      let result = Result { try operation(self.handle) }
      DispatchQueue.main.async { completion(result) }
    }
  }
  // Large directory walks can poll every few milliseconds. Send the current
  // viewport at human interaction speed, independently of that drain loop.
  func poll(generation: UInt64, visible: NSRange?, since: UInt64 = 0, includeEvents: Bool = false,
            completion: @escaping (Result<Reply, Error>) -> Void) {
    perform({ handle in
      if let range = visible, range.length > 0, range.location >= 0, range.location != NSNotFound {
        let now = ProcessInfo.processInfo.systemUptime
        if self.lastVisibleCheck.map({ now - $0 >= 0.75 }) ?? true {
          self.lastVisibleCheck = now
          cn_watch_visible(handle, generation, range.location, range.length)
        }
      } else if self.lastVisibleCheck != nil {
        self.lastVisibleCheck = nil
        cn_watch_visible(handle, generation, 0, 0)
      }
      return try decode(cn_poll(handle, since, includeEvents))
    }, completion: completion)
  }

  // Submitted from the UI. Superseded clicks need no range serialization or
  // engine call. Once running, the window's selection epoch gates the reply.
  private var selectionWork: DispatchWorkItem?
  func select(_ indices: IndexSet, generation: UInt64, in pages: ResultPages,
              completion: @escaping (Result<Reply, Error>) -> Void) {
    selectionWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      let result = Result {
        let ranges = indices.rangeView.map { [$0.lowerBound, $0.upperBound] }
        let cached = indices.count <= 1024 ? indices.compactMap { pages[$0]?.path } : []
        let fallback = cached.count == indices.count ? jsonString(cached) : "null"
        return try decode(cn_select(self.handle, generation, jsonString(ranges), fallback))
      }
      DispatchQueue.main.async { completion(result) }
    }
    selectionWork = work
    work.notify(queue: .main) { [weak self, weak work] in
      if self?.selectionWork === work { self?.selectionWork = nil }
    }
    queue.async(execute: work)
  }

  func scan(
    root: String, ignores: [String], includes: [String], patterns: [String] = [],
    progress: @escaping (Int) -> Void = { _ in },
    completion: @escaping (Result<Reply, Error>) -> Void
  ) {
    cn_cancel_scan()
    let request = SearchRequest(scan: true)
    let progressTimer = DispatchSource.makeTimerSource(queue: .main)
    progressTimer.schedule(deadline: .now(), repeating: .milliseconds(200))
    progressTimer.setEventHandler { progress(Int(cn_scan_count(request.pointer))) }
    progressTimer.resume()
    scanQueue.async {
      let replacement = ScannedIndex()
      let scanned = Result { () throws -> Reply in
        try root.withCString { r in
          try jsonString(ignores).withCString { i in
            try jsonString(includes).withCString { n in
              try jsonString(patterns).withCString { p in
                try decode(cn_scan(r, i, n, p, request.pointer, &replacement.handle))
              }
            }
          }
        }
      }
      self.queue.async {
        defer { cn_engine_close(replacement.handle) }
        let result = Result { () throws -> Reply in
          let reply = try scanned.get()
          guard reply.status == "ok" else { return reply }
          // Opening or closing an index, or Cancel Scan, discards a finished scan.
          guard cn_scan_current(request.pointer) else {
            return try JSONDecoder().decode(Reply.self, from: Data(#"{"status":"cancelled"}"#.utf8))
          }
          _ = try decode(cn_transfer_selection(self.handle, replacement.handle))
          cn_engine_close(self.handle)
          self.handle = replacement.handle
          replacement.handle = nil
          return reply
        }
        DispatchQueue.main.async {
          progressTimer.cancel()
          completion(result)
        }
      }
    }
  }

  /// With `keepCurrent`, the loaded index is replaced only after `path` opens,
  /// so a failed save or open leaves it usable; `saveCurrent` checkpoints it first.
  func open(
    _ path: String, keepCurrent: Bool = false, saveCurrent: Bool = false, updatePersonalScope: Bool = false,
    activatingFolder: PersonalFolder? = nil,
    completion: @escaping (Result<Reply, Error>) -> Void
  ) {
    cn_cancel()
    cn_cancel_scan()
    queue.async {
      if saveCurrent {
        do { try self.checkpoint() }
        catch {
          DispatchQueue.main.async { completion(.failure(OpenIndexError.checkpoint(error))) }
          return
        }
      }
      if let folder = activatingFolder {
        do { try PersonalFolderAccess.activate(folder) }
        catch {
          DispatchQueue.main.async { completion(.failure(OpenIndexError.permission(error))) }
          return
        }
      }
      if !keepCurrent {
        cn_engine_close(self.handle)
        self.handle = nil
      }
      var replacement: OpaquePointer?
      let result = Result { try path.withCString { try decode(cn_engine_open_scoped($0, updatePersonalScope, &replacement)) } }
        .mapError { OpenIndexError.open($0) as Error }
      if case .success = result {
        cn_engine_close(self.handle)
        self.handle = replacement
      } else {
        cn_engine_close(replacement)
      }
      DispatchQueue.main.async { completion(result) }
    }
  }

  func search(
    query: String, directory: String, sensitive: Bool, generation: UInt64,
    firstRow: Int = 0, sort: String = "null", flags: UInt8 = 0, category: String = "", omitted: [String] = [],
    completion: @escaping (Result<(Reply, [Row]), Error>) -> Void
  ) {
    let request = SearchRequest()
    queue.async {
      let result = Result { () throws -> (Reply, [Row]) in
        if self.appliedOmissions != omitted {
          _ = try decode(cn_set_omissions(self.handle, jsonString(omitted)))
          self.appliedOmissions = omitted
        }
        if self.appliedSort != sort {
          _ = try sort.withCString { try decode(cn_sort(self.handle, $0)) }
          self.appliedSort = sort
        }
        let reply = try query.withCString { q in
          try directory.withCString { d in
            try category.withCString { try decode(cn_search_ex(self.handle, request.pointer, generation, q, d, sensitive, flags, $0)) }
          }
        }
        guard reply.status == "ok", let total = reply.total, total > 0 else { return (reply, []) }
        // A live refresh can remove the last page while the view is scrolled to it.
        let start = ResultPages.start(min(max(0, firstRow), total - 1))
        return (reply, try Row.readPage(self.handle, generation: generation, start: start, count: ResultPages.length))
      }
      DispatchQueue.main.async { completion(result) }
    }
  }

  func rows(generation: UInt64, start: Int, completion: @escaping ([Row]) -> Void) {
    queue.async {
      let rows = (try? Row.readPage(self.handle, generation: generation, start: start, count: ResultPages.length)) ?? []
      DispatchQueue.main.async { completion(rows) }
    }
  }

  private func checkpoint() throws {
    if let handle { _ = try decode(cn_checkpoint(handle, true)) }
  }

  // On a write failure keep the handle, IPC binding and query state intact.
  // Only the UI can explicitly discard changes, on the main queue.
  func close(save: Bool = false, discardOnFailure: ((Error) -> Bool)? = nil,
             completion: @escaping (Error?) -> Void) {
    cn_cancel()
    cn_cancel_scan()
    queue.async {
      do {
        if save { try self.checkpoint() }
      } catch {
        DispatchQueue.main.async {
          if discardOnFailure?(error) == true { self.close(completion: completion) }
          else { completion(error) }
        }
        return
      }
      cn_engine_close(self.handle)
      self.handle = nil
      DispatchQueue.main.async { completion(nil) }
    }
  }

  deinit { cn_engine_close(handle) }
}

// A scan's new index, passed from the scan queue to the engine queue.
private final class ScannedIndex: @unchecked Sendable {
  var handle: OpaquePointer?
}

// Captures keep the request alive through its queued operation and any
// concurrent reads of the scan progress counter.
private final class SearchRequest: @unchecked Sendable {
  let pointer: OpaquePointer
  init(scan: Bool = false) { pointer = scan ? cn_scan_request_new()! : cn_request_new()! }
  deinit { cn_request_free(pointer) }
}
