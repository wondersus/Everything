import AppKit
import CNative
import SwiftUI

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
struct SavedSearch: Codable, Identifiable {
  var id: UUID = UUID()
  var name: String
  var alias: String? = nil
  var state: SearchState
}
struct RecentSearch: Codable, Identifiable {
  var id: UUID = UUID()
  var state: SearchState
  var usedAt: Date = Date()
}
private struct SearchLibraryDocument: Codable {
  var version = 1
  var runs: [RunRecord]? = nil
  var omitted: [String]? = nil
  var saved: [SavedSearch] = []
  var recent: [RecentSearch] = []
}

@available(macOS 14, *)
@Observable final class SearchLibrary {
  private(set) var runs: [RunRecord] = []
  private(set) var omitted: [String] = []
  private(set) var saved: [SavedSearch] = []
  private(set) var recent: [RecentSearch] = []
  var error: String? {
    didSet { if let error = error { onError?(error) } }
  }
  @ObservationIgnored var onError: ((String) -> Void)?
  @ObservationIgnored var willRemoveHistory: ((SearchState?) -> Void)?
  @ObservationIgnored private var writable = true
  private let url: URL?
  private let queue = DispatchQueue(label: "everything.search-library")
  // Only accessed on queue. A failed write prevents later queued writes from masking it.
  @ObservationIgnored private var writeFailure: Error?
  init(url: URL?) {
    self.url = url
    guard let url = url else { return }
    do {
      let data = try Data(contentsOf: url)
      let doc = try JSONDecoder().decode(SearchLibraryDocument.self, from: data)
      guard doc.version == 1 else { throw messageError("Unsupported search library version") }
      runs = doc.runs ?? []
      omitted = doc.omitted ?? []
      saved = doc.saved
      recent = Array(doc.recent.prefix(100))
    } catch let e as NSError
      where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError
    {
      // A new installation starts with an empty library.
    } catch {
      writable = false
      self.error =
        "Cannot load search library: \(error.localizedDescription). The original file has been preserved."
    }
  }
  func record(_ state: SearchState) {
    guard !state.isEmpty, writable else { return }
    recent.removeAll { $0.state == state }
    recent.insert(RecentSearch(state: state), at: 0)
    recent = Array(recent.prefix(100))
    persist()
  }
  func save(name: String, state: SearchState, id: UUID? = nil, alias: String? = nil) throws {
    guard writable else { throw messageError(error ?? "Search library is unavailable") }
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw messageError("Enter a name for the saved search.") }
    guard
      !saved.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
      )
    else {
      throw messageError("A saved search with that name already exists.")
    }
    let macro = alias?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let macro, !macro.isEmpty {
      guard macro.range(of: "^[a-z][a-z0-9_-]{0,47}$", options: .regularExpression) != nil,
        !saved.contains(where: { $0.id != id && $0.alias == macro }) else {
        throw messageError("宏名称须以字母开头，并使用唯一的字母、数字、下划线或短横线组合。")
      }
      guard !state.sensitive, (state.flags ?? 0) == 0 else { throw messageError("表达式宏使用当前搜索框的匹配选项。请先重置开关，或留空宏名称保存书签。") }
    }
    if let id = id, let i = saved.firstIndex(where: { $0.id == id }) {
      if let macro { saved[i].alias = macro.isEmpty ? nil : macro }
      saved[i].name = name
      saved[i].state = state
    } else {
      saved.append(SavedSearch(name: name, alias: macro?.isEmpty == false ? macro : nil, state: state))
    }
    persist()
  }
  func deleteSaved(_ id: UUID) {
    guard writable else { return }
    saved.removeAll { $0.id == id }
    persist()
  }
  func deleteRecent(_ id: UUID) {
    guard writable, let entry = recent.first(where: { $0.id == id }) else { return }
    willRemoveHistory?(entry.state)
    recent.removeAll { $0.id == id }
    persist()
  }
  func clearHistory() {
    guard writable else { return }
    willRemoveHistory?(nil)
    recent = []
    persist()
  }
  func recordOpen(_ paths: [String]) {
    guard writable, !paths.isEmpty else { return }
    var old = Dictionary(runs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
    let now = Date()
    for path in paths { old[path] = RunRecord(path: path, uses: (old[path]?.uses ?? 0) + 1, last: now) }
    runs = Array(old.values.sorted { $0.last > $1.last }.prefix(10000)); persist()
  }
  func clearRuns() { guard writable else { return }; runs.removeAll(); persist() }
  func omit(_ paths: [String]) { guard writable else { return }; omitted = Array(Set(omitted + paths)).sorted(); persist() }
  func unomit(_ path: String?) {
    guard writable else { return }
    if let path { omitted.removeAll { $0 == path } } else { omitted.removeAll() }
    persist()
  }
  private func persist() {
    guard writable, let url = url else { return }
    let doc = SearchLibraryDocument(runs: runs, omitted: omitted, saved: saved, recent: recent)
    queue.async { [weak self] in
      guard let self = self, self.writeFailure == nil else { return }
      do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        try FileManager.default.createDirectory(
          at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
      } catch {
        self.writeFailure = error
        DispatchQueue.main.async {
          self.writable = false
          self.error = "Cannot save search library: \(error.localizedDescription)"
        }
      }
    }
  }
  func flush() throws { try queue.sync { if let error = writeFailure { throw error } } }
}

@available(macOS 14, *)
extension Model {
  var currentSearchState: SearchState {
    SearchState(query: query, directory: directory, sensitive: sensitive, collectionID: collection == .all ? nil : collection.rawValue, flags: matchFlags == 0 ? nil : matchFlags)
  }
  /// `record` is false while browsing history, so browsing does not reorder it;
  /// Return or moving into the results records the search as usual.
  func restoreSearch(_ state: SearchState, record: Bool = true) {
    historyRecordWork?.cancel()
    suppressedHistoryState = record ? nil : state
    recordRequestedState = record ? state : nil
    query = state.query
    directory = state.directory
    sensitive = state.sensitive
    collection = FileCollection(rawValue: state.collectionID ?? "") ?? .all
    matchFlags = state.flags ?? 0
    observedSearchState = state  // suppress SwiftUI's separate onChange callbacks
    activeTab = "files"
    inputAt = ProcessInfo.processInfo.systemUptime
    libraryOpen = false
    submit()
    focusSearch()
  }
  func recordSuccessfulSearch(_ state: SearchState, ticket: UInt64) {
    successfulSearchState = state
    successfulSearchTicket = ticket
    historyRecordWork?.cancel()
    guard suppressedHistoryState != state else { return }
    if recordRequestedState == state {
      keepNavigation(state)
      library.record(state)
      recordRequestedState = nil
      return
    }
    let work = DispatchWorkItem { [weak self] in
      guard let self = self, !self.closed, self.currentSearchState == state,
        self.successfulSearchTicket == ticket, self.successfulSearchState == state
      else { return }
      self.keepNavigation(state)
      self.library.record(state)
    }
    historyRecordWork = work
    DispatchQueue.main.asyncAfter(
      deadline: .now() + max(0, 2 - (ProcessInfo.processInfo.systemUptime - inputAt)), execute: work
    )
  }
  func suppressHistoryRecording(_ state: SearchState?) {
    guard state == nil || state == currentSearchState else { return }
    historyRecordWork?.cancel()
    recordRequestedState = nil
    suppressedHistoryState = currentSearchState
  }
}

@available(macOS 14, *)
struct SearchLibraryView: View {
  var model: Model
  var library: SearchLibrary
  @ViewState private var filter = ""
  @ViewState private var editID: UUID?
  @ViewState private var name = ""
  @ViewState private var editing = false
  @ViewState private var alias = ""
  @ViewState private var pane = 0
  @ViewState private var stateToSave: SearchState?
  @ViewState private var error: String?
  @FocusState private var editingName: Bool
  var body: some View {
    VStack(spacing: 12) {
      EverythingSegments("资料库", selection: $pane,
        options: [(0, "搜索与书签"), (1, "运行记录"), (2, "隐藏结果")])
        .frame(maxWidth: .infinity)
      if pane == 0 { searches } else { LibraryActivityView(model: model, pane: pane) }
    }.padding(16).frame(width: 460, height: 412)
  }
  private var canSaveBookmark: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private func saveBookmark() {
    guard canSaveBookmark else { return }
    do {
      try library.save(
        name: name, state: stateToSave ?? model.currentSearchState, id: editID, alias: alias)
      editing = false
      error = nil
    } catch { self.error = error.localizedDescription }
  }
  private var searches: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("书签").font(BrandType.heading)
        Spacer()
        Button("保存当前搜索") {
          editID = nil
          name = ""
          alias = ""
          stateToSave = model.currentSearchState
          error = nil
          editing = true
        }.everythingButtonStyle().disabled(editing)
      }
      TextField("筛选书签或搜索记录", text: $filter)
        .everythingFieldStyle().accessibilityLabel("筛选书签或搜索记录")
      if editing {
        HStack(spacing: 8) {
          TextField("书签名称", text: $name)
            .focused($editingName).everythingFieldStyle().accessibilityLabel("书签名称")
            .onAppear { editingName = true }
          TextField("宏名称（可选）", text: $alias)
            .everythingFieldStyle().frame(width: 126).accessibilityLabel("宏名称（可选）")
          FieldAction(title: "取消") {
            editing = false
            error = nil
          }.keyboardShortcut(.cancelAction)
          FieldAction(title: "保存", prominent: true, action: saveBookmark).disabled(!canSaveBookmark)
        }.onSubmit { saveBookmark() }
      }
      if let error = error ?? library.error { Text(error).font(BrandType.caption).foregroundColor(.red) }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 8) {
          Text("收藏的搜索").font(BrandType.heading)
          if library.saved.isEmpty {
            Text("可将常用的查询与目录范围保存到这里。").foregroundColor(.secondary)
          }
          ForEach(
            library.saved.filter {
              filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
                || $0.state.detail.localizedCaseInsensitiveContains(filter)
            }
          ) { item in
            HStack {
              entry(item.alias.map { item.name + " · " + $0 + ":" } ?? item.name, state: item.state)
              Menu("管理书签「\(item.name)」", systemImage: "ellipsis") {
                Button("重命名…") {
                  editID = item.id
                  alias = item.alias ?? ""
                  name = item.name
                  stateToSave = item.state
                  error = nil
                  editing = true
                }
                Button("用当前搜索更新") {
                  do {
                    try library.save(name: item.name, state: model.currentSearchState, id: item.id)
                  } catch { self.error = error.localizedDescription }
                }
                Button("删除", role: .destructive) { library.deleteSaved(item.id) }
              }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: 24, height: 24).contentShape(Rectangle())
                .accessibilityIdentifier("bookmark-menu-\(item.id)")
                .disabled(editing).help("管理书签「\(item.name)」")
            }
          }
          Divider()
          HStack {
            Text("最近搜索").font(BrandType.heading)
            Spacer()
            Button("清空历史", role: .destructive) { library.clearHistory() }
              .everythingButtonStyle().disabled(library.recent.isEmpty)
          }
          ForEach(
            library.recent.filter {
              filter.isEmpty || $0.state.detail.localizedCaseInsensitiveContains(filter)
            }
          ) { item in
            HStack {
              entry(
                item.state.query.isEmpty ? item.state.directory : item.state.query,
                state: item.state)
              InlineIconButton(symbol: "xmark") { library.deleteRecent(item.id) }
                .font(.system(size: 11, weight: .medium))
                .help("从历史中移除").accessibilityLabel("从历史中移除「\(item.state.detail)」")
            }
          }
        }.padding(.vertical, 4).padding(.trailing, 6)
      }
    }.frame(maxHeight: .infinity, alignment: .top)
  }
  private func entry(_ title: String, state: SearchState) -> some View {
    Button {
      model.restoreSearch(state)
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).lineLimit(1)
        if state.detail != title {
          Text(state.detail).font(BrandType.caption).foregroundStyle(.secondary).lineLimit(2)
        }
      }.frame(maxWidth: .infinity, minHeight: 26, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).help(state.detail)
  }
}
