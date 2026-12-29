import AppKit
import CNative
import SwiftUI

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

@available(macOS 14, *)
struct BrandMark: View {
  let size: CGFloat
  static let artwork = Bundle.main.url(forResource: "Brand-64", withExtension: "png").flatMap(
    NSImage.init(contentsOf:))
  var body: some View {
    Group {
      if let art = Self.artwork {
        Image(nsImage: art).resizable().interpolation(.high).scaledToFit()
      } else {
        Image(systemName: "magnifyingglass")
      }
    }.frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

@available(macOS 14, *)
struct SidebarBrand: View {
  @EnvironmentObject private var reminder: FullDiskAccessReminder

  var body: some View {
    HStack(spacing: 5) {
      BrandMark(size: 42)
      Text("Everything").font(BrandType.font(18, .bold, relativeTo: .title2))
        .lineLimit(1).minimumScaleFactor(0.82)
        .accessibilityIdentifier("sidebar-app-name")
    }
    // The permission probe completes asynchronously. Keep the wordmark in
    // the same lane whether or not the optional action is present.
    .padding(.trailing, 32)
    .overlay(alignment: .trailing) {
      if reminder.needsAttention {
        Button(action: reminder.present) {
          Image(systemName: "exclamationmark")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(BrandType.accent)
            .frame(width: 18, height: 18)
        }
        .everythingButtonStyle(shape: .circle).controlSize(.small)
        .accessibilityLabel("完全磁盘访问权限提醒")
        .accessibilityIdentifier("full-disk-access-reminder")
        .help("查看完全磁盘访问权限说明")
        .frame(width: 25, height: 25)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.leading, 12).padding(.trailing, 9)
    .padding(.top, 5).padding(.bottom, 11)
  }
}

@available(macOS 14, *)
struct WorkspaceSidebar: View {
  let model: Model

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SidebarBrand()
      SidebarRows(model: model)
      Divider().padding(.horizontal, 17)
      SidebarIndexButton(model: model)
    }
  }
}

@available(macOS 14, *)
private struct SidebarRows: View {
  @Bindable var model: Model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  private var accent: Color { .accentColor }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 3) {
        section("资料库")
        ForEach([FileCollection.all, .recent]) { item in collection(item) }
        nav("索引动态", "waveform.path.ecg", active: model.activeTab == "events") {
          model.activeTab = "events"
        }
        section("文件类型").padding(.top, 19)
        ForEach([
          FileCollection.folders, .documents, .images, .audio, .media, .archives, .code, .apps,
        ]) { item in collection(item) }
        HStack {
          section("已存搜索")
          Spacer()
          Button {
            model.libraryOpen = true
          } label: {
            Image(systemName: "plus").font(.system(size: 12, weight: .medium))
              .frame(width: 16, height: 16)
          }
          .everythingButtonStyle(shape: .circle).controlSize(.small)
          .help("管理已存搜索").accessibilityLabel("管理已存搜索")
        }.padding(.top, 14).padding(.trailing, 5)
        if model.library.saved.isEmpty {
          nav("保存当前搜索", "bookmark", active: false) { model.libraryOpen = true }
        } else {
          ForEach(model.library.saved) { item in
            nav(item.name, "bookmark", active: false) { model.restoreSearch(item.state) }
          }
        }
      }
      .backgroundPreferenceValue(SelectedRowBounds.self) { anchor in
        GeometryReader { geometry in
          SidebarSelection(
            rect: anchor.map { geometry[$0] },
            color: NSColor(
                accent.opacity(contrast == .increased ? 0.38 : (scheme == .dark ? 0.25 : 0.14))),
            reduceMotion: reduceMotion)
        }.allowsHitTesting(false).accessibilityHidden(true)
      }
      .padding(.horizontal, 11).padding(.bottom, 12)
    }.scrollIndicators(.automatic)
  }
  private func section(_ text: String) -> some View {
    Text(text).font(BrandType.captionStrong).foregroundStyle(.secondary).padding(.horizontal, 11)
      .padding(.bottom, 4)
  }
  private func collection(_ item: FileCollection) -> some View {
    nav(item.title, item.symbol, active: model.activeTab == "files" && model.collection == item) {
      if model.activeTab != "files" { model.activeTab = "files" }
      model.collection = item
    }
  }
  private func nav(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 11) {
        Image(systemName: icon).font(.system(size: 14, weight: .medium))
          .frame(width: 19).foregroundStyle(active ? accent : .secondary)
        Text(title).font(BrandType.body).lineLimit(1).truncationMode(.tail)
        Spacer()
      }.padding(.horizontal, 11).frame(minHeight: 31).contentShape(Rectangle())
        .anchorPreference(key: SelectedRowBounds.self, value: .bounds) { active ? $0 : nil }
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
      .background { if SidebarMotionCheck.enabled { SidebarProbeAnchor(title: title) } }
  }
}

@available(macOS 14, *)
private struct SidebarIndexButton: View {
  let model: Model
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    Button {
      model.settingsTab = "index"
      openSettings()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: model.offlineCatalog ? "externaldrive" : "internaldrive")
          .font(.system(size: 17)).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 3) {
          Text(model.offlineCatalog ? "离线文件清单" : "索引设置").font(.callout.weight(.medium))
          Text("\(model.indexedCount.formatted()) 项").font(BrandType.caption).monospacedDigit()
            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
      }.padding(.vertical, 4).contentShape(Rectangle())
    }
    .everythingButtonStyle(shape: .roundedRectangle(radius: 15))
    .accessibilityLabel("索引设置").accessibilityValue("\(model.indexedCount.formatted()) 项")
    .help("调整索引目录和排除规则")
    .padding(.horizontal, 11).padding(.vertical, 9)
  }
}

@available(macOS 14, *)
private struct WorkspaceHeader: View {
  @Bindable var model: Model
  let narrowDetail: Bool
  private var isFiles: Bool { model.activeTab == "files" }
  private var title: String { isFiles ? model.collection.title : "索引动态" }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      WorkspaceSearchBar(model: model).padding(.horizontal, 24)
      if isFiles && model.hasCriteria {
        ActiveCriteria(model: model).padding(.horizontal, 24).padding(.top, 8)
      }
    }.padding(.bottom, 12)
  }

  private var header: some View {
    HStack(spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(title).font(BrandType.title).lineLimit(1).layoutPriority(1)
          .accessibilityAddTraits(.isHeader)
        Label(
          model.offlineCatalog
            ? URL(fileURLWithPath: model.snapshot).lastPathComponent
            : (model.snapshotOnly ? "索引快照" : "这台 Mac"),
          systemImage: model.offlineCatalog ? "externaldrive" : "internaldrive"
        ).font(BrandType.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
      Spacer()
      if isFiles {
        if model.fuzzySearch {
          Button { model.fuzzySearch = false } label: {
            HStack(spacing: 5) {
              Text("模糊").font(BrandType.captionStrong)
              Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
            }.lineLimit(1).fixedSize().frame(minHeight: 18).contentShape(Rectangle())
          }
          .everythingButtonStyle().controlSize(.regular)
          .accessibilityLabel("关闭模糊搜索")
          .help("关闭模糊搜索（⌥⌘F）")
        }
        Button {
          model.advancedOpen = true
        } label: {
          if narrowDetail {
            Image(systemName: "slider.horizontal.3")
              .font(.system(size: 15, weight: .medium)).frame(width: 26, height: 26)
          } else {
            Label("高级搜索", systemImage: "slider.horizontal.3")
          }
        }
        .everythingButtonStyle(shape: narrowDetail ? .circle : .capsule).controlSize(.large)
        .accessibilityLabel("高级搜索").help("高级搜索（⇧⌘F）")
      }
    }.padding(.horizontal, 24).padding(.top, 13).padding(.bottom, 10)
  }
}

@available(macOS 14, *)
private struct WorkspaceSearchBar: View {
  @Bindable var model: Model
  @ViewState private var queryFocused = false
  @ViewState private var querySelection: NSRange?
  @Environment(\.controlActiveState) private var activeState
  private var isFiles: Bool { model.activeTab == "files" }

  var body: some View {
    ControlGlassGroup {
      HStack(spacing: 10) {
        SearchField(
          text: isFiles ? $model.query : $model.eventFilter,
          placeholder: isFiles
            ? (model.fuzzySearch ? "模糊搜索文件名…" : "搜索文件名、路径或表达式…")
            : "按路径筛选索引动态…",
          accessibilityLabel: isFiles ? "搜索" : "筛选动态",
          onEdit: { if isFiles { model.changed() } },
          onSubmit: {
            if isFiles {
              model.rememberQuery()
              model.submit()
            }
          },
          onFocus: { queryFocused = $0 },
          onCreate: { [weak model = self.model] in model?.queryField = $0 }
        )
        .frame(minWidth: 80, maxWidth: .infinity)
        .frame(height: SearchField.height)
        .modifier(SearchChrome(focused: queryFocused && activeState == .key))
        if isFiles {
          FolderFilterButton(model: model)
          Button {
            if !model.matchOptionsOpen {
              querySelection = model.activeQueryEditor?.selectedRange()
            }
            model.matchOptionsOpen.toggle()
          } label: {
            Image(systemName: "line.3.horizontal.decrease")
              .font(.system(size: 15, weight: .medium)).frame(width: 26, height: 26)
              .foregroundStyle(model.hasCriteria || model.fuzzySearch ? Color.accentColor : Color.primary)
          }.everythingButtonStyle(shape: .circle).controlSize(.large).accessibilityLabel(
            "匹配选项"
          ).accessibilityValue((model.matchOptionsOpen ? "已展开" : "已收起") + (model.fuzzySearch ? "，模糊搜索已开启" : ""))
            .help("匹配选项、模糊搜索与文件夹范围")
            .popover(isPresented: $model.matchOptionsOpen, arrowEdge: .bottom) {
              MatchOptions(model: model)
                .onDisappear {
                  guard !model.closed, !model.resultsFocused, !model.advancedOpen,
                    model.queryField?.window?.attachedSheet == nil else { return }
                  model.focusSearch()
                  guard let editor = model.activeQueryEditor, !editor.hasMarkedText() else { return }
                  let end = (editor.string as NSString).length
                  let range = querySelection ?? NSRange(location: end, length: 0)
                  if NSMaxRange(range) <= end { editor.setSelectedRange(range) }
                }
            }
        }
      }
    }
  }
}

@available(macOS 14, *)
private struct FolderFilterButton: View {
  let model: Model
  private var isActive: Bool { model.collection == .folders }

  var body: some View {
    Button {
      model.collection = isActive ? .all : .folders
    } label: {
      Image(systemName: isActive ? "folder.fill" : "folder")
        .font(.system(size: 15, weight: .medium)).frame(width: 26, height: 26)
    }
    .everythingButtonStyle(prominent: isActive, shape: .circle).controlSize(.large)
    .accessibilityLabel("仅显示文件夹")
    .accessibilityValue(isActive ? "已启用" : "已关闭")
    .help(isActive ? "显示所有类型" : "仅显示文件夹")
  }
}

@available(macOS 14, *)
struct ContentView: View {
  @Bindable var model: Model
  @ViewState private var eventSelection = Set<EventRow.ID>()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @ViewState private var narrowDetail = false
  @Environment(\.openSettings) private var openSettings
  private var isFiles: Bool { model.activeTab == "files" }
  var body: some View {
    NavigationSplitView(columnVisibility: $model.sidebarVisibility) {
      WorkspaceSidebar(model: model).navigationSplitViewColumnWidth(min: 184, ideal: 209, max: 255)
    } detail: {
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 0) {
          if model.tabs.count > 1 {
            QueryTabBar(model: model)
            Divider()
          }
          WorkspaceHeader(model: model, narrowDetail: narrowDetail)
          if let error = model.error {
            notice(error, symbol: "exclamationmark.triangle", dismiss: { model.error = nil })
          }
          if let message = model.shortcutMessage {
            notice(message, symbol: "keyboard", dismiss: { model.shortcutMessage = nil })
          }
          Divider()
          if isFiles {
            WorkspaceResults(model: model)
          } else {
            eventsTable
          }
          Divider()
          WorkspaceStatus(model: model, isFiles: isFiles)
        }
        .frame(minWidth: 285, maxWidth: .infinity)
        if model.inspectOpen && !narrowDetail {
          HStack(spacing: 0) {
            Divider()
            FileInspector(model: model)
              .frame(width: 224)
              .background { InspectorBounds() }
          }
          .transition(.move(edge: .trailing))
        }
      }
      .clipped()
      .animation(narrowDetail || reduceMotion ? nil : .easeOut(duration: 0.20), value: model.inspectOpen)
      .onGeometryChange(for: Bool.self) {
        $0.size.width < 735
      } action: {
        narrowDetail = $0
      }

      .toolbar {
        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            model.libraryOpen.toggle()
          } label: {
            Label("搜索记录和书签", systemImage: "clock.arrow.circlepath")
              .foregroundStyle(.primary)
          }
          .popover(isPresented: $model.libraryOpen) {
            SearchLibraryView(model: model, library: model.library)
          }
          .help("搜索记录和书签")
          Button {
            model.inspectOpen.toggle()
          } label: {
            Label("文件信息", systemImage: "sidebar.trailing")
              .foregroundStyle(.primary)
          }.help("文件信息").accessibilityValue(model.inspectOpen ? "已展开" : "已收起")
            .popover(
              isPresented: Binding(
                get: { narrowDetail && model.inspectOpen },
                set: { if narrowDetail { model.inspectOpen = $0 } })
            ) {
              FileInspector(model: model).frame(width: 244, height: 370)
                .background { InspectorBounds() }.everythingTypography()
            }
          Menu {
            Button("高级搜索…") { model.advancedOpen = true }
            Toggle("按相关性排序", isOn: $model.relevanceSorting).disabled(!isFiles)
            Button("打开索引或 EFU 清单…") { model.choose() }.disabled(model.scanning || model.loading)
            Button("从 ETP 获取清单…") { model.remoteOpen = true }.disabled(
              model.scanning || model.loading)
            Button("导出搜索结果…") { model.exportResults() }.disabled(!model.ready || model.searching)
            Divider()
            Button("设置…") { openSettings() }
          } label: {
            Label("更多操作", systemImage: "ellipsis")
              .foregroundStyle(.primary)
          }.menuIndicator(.hidden).help("更多操作")
        }
      }
    }
    .navigationSplitViewStyle(.balanced)
    .frame(minWidth: 740, minHeight: 475)
    .sheet(isPresented: $model.remoteOpen) { RemoteCatalogView(model: model) }
    .sheet(isPresented: $model.batchOpen, onDismiss: { model.batchPaths = [] }) {
      BatchRenameView(model: model)
    }
    .sheet(isPresented: $model.advancedOpen) { AdvancedSearch(model: model) }
    .background { SearchChangeObserver(model: model) }
    .onChange(of: model.activeTab) {
      model.restoredSelection = nil
      model.selectionChanged(IndexSet())
      model.actions.preview.hide()
      eventSelection = []
      if !isFiles {
        model.tableAction = nil
        model.resultsFocused = false
        model.inspectOpen = false
      }
      model.focusSearch()
    }
  }

  private func notice(_ text: String, symbol: String, dismiss: @escaping () -> Void) -> some View {
    HStack {
      Image(systemName: symbol).foregroundStyle(.orange)
      Text(text).font(BrandType.body).textSelection(.enabled)
      Spacer()
      Button(action: dismiss) { Image(systemName: "xmark").frame(width: 16, height: 16) }
        .everythingButtonStyle(shape: .circle).controlSize(.small)
        .accessibilityLabel("关闭提示").help("关闭提示")
    }.padding(.horizontal, 24).padding(.bottom, 8)
  }
  private var eventsTable: some View {
    Table(model.filteredEvents, selection: $eventSelection) {
      TableColumn("时间") { row in
        Text(Date(timeIntervalSince1970: row.event.time), style: .time)
          .font(BrandType.font(13)).monospacedDigit().foregroundStyle(.secondary)
      }.width(76)
      TableColumn("动态") { row in
        Text(row.event.action).font(BrandType.font(13)).lineLimit(1).help(row.event.flags)
      }.width(min: 70, ideal: 96, max: 160)
      TableColumn("名称") { row in
        Text(row.event.name).lineLimit(1).truncationMode(.middle)
      }.width(min: 85, ideal: 200)
      TableColumn("位置") { row in
        Text(DisplayPath.readable(row.event.folder, root: model.root, offline: false))
          .font(BrandType.font(13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
    }
    .tableStyle(.inset)
    .alternatingRowBackgrounds(.disabled)
    .scrollContentBackground(reduceTransparency ? .visible : .hidden)
    .overlay {
      if model.filteredEvents.isEmpty {
        ContentUnavailableView {
          Label(
            model.eventFilter.isEmpty ? "暂无文件系统动态" : "没有匹配的动态", systemImage: "waveform.path.ecg")
        } description: {
          Text(model.eventFilter.isEmpty ? "实时索引收到的文件变更会显示在这里。" : "可更改路径关键词，或清除当前筛选。")
        } actions: {
          if !model.eventFilter.isEmpty {
            Button("清除筛选") { model.eventFilter = "" }.everythingButtonStyle()
          }
        }
      }
    }
    .contextMenu(forSelectionType: EventRow.ID.self) { ids in
      let paths = model.filteredEvents.filter { ids.contains($0.id) }.map(\.event.path)
      Button("在访达中显示") { model.actions.perform("reveal", paths: paths) }
      Button("复制路径") { model.actions.perform("paths", paths: paths) }
    } primaryAction: { ids in
      model.actions.perform(
        "open", paths: model.filteredEvents.filter { ids.contains($0.id) }.map(\.event.path))
    }
  }
}

@available(macOS 14, *)
private struct SearchChangeObserver: View {
  let model: Model
  var body: some View {
    Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
      .onChange(of: model.currentSearchState) { model.changed() }
  }
}

@available(macOS 14, *)
private struct WorkspaceResults: View {
  let model: Model
  private var requestedFolder: PersonalFolder? {
    guard !model.snapshotOnly, model.prefs.localSearchEnabled,
      let folder = PersonalFolder.addressed(in: model.query, directory: model.directory),
      model.folderNeedsAccess(folder) else { return nil }
    return folder
  }
  var body: some View {
    ResultsTable(model: model)
      .overlay {
        if model.ready && model.total == 0 && model.error == nil && model.emptyResultIsFinal {
          ContentUnavailableView {
            if let folder = requestedFolder {
              Label("\(folder.title)未加入索引", systemImage: "folder.badge.questionmark")
            } else {
              Label(model.automaticRescanPaused ? "现有索引中没有匹配的文件" : "没有匹配的文件",
                systemImage: "magnifyingglass")
                .accessibilityIdentifier("search-empty")
            }
          } description: {
            if let folder = requestedFolder {
              Text(model.folderAccessError ?? "允许读取\(folder.title)后，Everything 会加入该目录并重新搜索。")
            } else if model.automaticRescanPaused {
              Text("索引更新未完成。可在底栏重新扫描。")
            } else {
              Text("可缩短关键词，或调整类型与搜索范围。")
            }
          } actions: {
            if let folder = requestedFolder {
              Button("授权\(folder.title)…") { model.requestFolderAccess(folder) }
                .everythingButtonStyle().disabled(!model.canRequestFolderAccess)
            } else if model.currentSearchState != SearchState(query: "", directory: "", sensitive: false) {
              Button("查看全部文件") {
                model.restoreSearch(SearchState(query: "", directory: "", sensitive: false))
              }
              .everythingButtonStyle()
            }
          }
        } else if !model.ready {
          if model.scanning || model.loading {
            VStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text(model.scanning ? "正在建立索引 · \(model.indexedCount.formatted()) 项" : "正在打开索引")
                .font(BrandType.body).monospacedDigit()
              Text("可先输入文件名或路径，索引就绪后自动搜索。")
                .font(BrandType.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center).padding(.horizontal)
          } else if model.needsIndex && !model.snapshotOnly {
            ContentUnavailableView {
              Label("索引尚未建立", systemImage: "externaldrive")
            } description: {
              Text("重新扫描会保留当前搜索条件。")
            } actions: {
              Button("重新扫描") { model.rescan() }.everythingButtonStyle()
            }
          }
        }
      }
      .overlay(alignment: .topTrailing) { PendingSearch(model: model) }
  }
}

@available(macOS 14, *)
private struct PendingSearch: View {
  let model: Model
  @ViewState private var slowQuery = false
  var body: some View {
    ZStack {
      if slowQuery && model.searching && !model.searchIsBackground {
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text("正在搜索").font(BrandType.caption)
        }.padding(.vertical, 5).padding(.horizontal, 10).background(
          .regularMaterial, in: Capsule()
        )
        .padding(10).allowsHitTesting(false)
      }
    }
    .task(id: model.searching) {
      slowQuery = false
      guard model.searching, !model.searchIsBackground else { return }
      do {
        try await Task.sleep(for: .milliseconds(240))
        slowQuery = true
      } catch {}
    }
  }
}

@available(macOS 14, *)
private struct WorkspaceStatus: View {
  @Environment(\.openSettings) private var openSettings
  let model: Model
  let isFiles: Bool
  private var count: Int { isFiles ? model.total : model.filteredEvents.count }
  private var indexState: String {
    if model.updatingIndex { return model.ready ? "正在更新索引" : "正在建立索引" }
    if model.loading { return "正在载入" }
    if model.rescanNeeded || model.needsIndex { return "需要重建索引" }
    if !model.ready { return "索引未就绪" }
    if model.walking { return "正在同步" }
    if model.snapshotOnly { return "只读索引" }
    return model.live ? "实时更新" : "已暂停"
  }
  var body: some View {
    HStack(spacing: 7) {
      if model.updatingIndex || model.walking || model.loading {
        ProgressView().controlSize(.mini)
      } else {
        Circle().fill(
          model.rescanNeeded || model.needsIndex ? Color.orange : model.ready && model.live ? .green : .secondary
        ).frame(width: 7, height: 7)
      }
      Text(indexState)
      if !model.snapshotOnly {
        Button {
          if model.scanning { cn_cancel_scan() } else { model.rescan() }
        } label: {
          Image(systemName: model.scanning ? "xmark" : "arrow.clockwise")
            .font(.system(size: 12, weight: .medium)).frame(width: 16, height: 16)
        }
        .everythingButtonStyle(shape: .circle).controlSize(.small)
        .accessibilityLabel(model.scanning ? "取消扫描" : "重新扫描").help(
          model.scanning ? "取消扫描" : "重新扫描"
        ).disabled(model.loading)
      }
      if !model.snapshotOnly {
        Button(model.localSearchAccess?.folders["Desktop"] == .permission ? "桌面未加入索引" : "搜索范围") {
          model.settingsTab = "privacy"
          openSettings()
        }.everythingButtonStyle().controlSize(.small)
          .foregroundStyle(.primary).help("查看本地文件的索引范围")
      }
      Spacer()
      if model.selectionCount > 0 && isFiles {
        Text("已选 \(model.selectionCount.formatted()) 项").help("当前选中的文件和文件夹")
      }
      if model.ready && (!isFiles || count > 0 || model.emptyResultIsFinal) {
        Text("\(count.formatted()) 个结果").layoutPriority(1)
          .accessibilityIdentifier("search-result-count")
        if isFiles {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
              Divider().frame(height: 10)
              Image(systemName: "timer")
              Text(model.backendMS < 1 ? "< 1 ms" : "\(Int(model.backendMS.rounded())) ms")
            }.fixedSize().help("最近一次查询和排序耗时")
            Color.clear.frame(width: 0, height: 0)
          }
        }
      }
    }.font(BrandType.caption).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 18)
      .frame(height: 35)
  }
}
