import AppKit
import SwiftUI

fileprivate enum ResultCellContent: Equatable {
  case loading
  case name(path: String, directory: Bool, highlights: [String], sensitive: Bool, fuzzy: FuzzyHighlights, offline: Bool)
  case path(String, highlights: [String], sensitive: Bool, root: String, offline: Bool)
  case size(Int64?)
  case date(UInt32?)

  init(_ item: Row?, column: String, highlights: [String], sensitive: Bool, offline: Bool,
    fuzzy: FuzzyHighlights, root: String) {
    guard let item else { self = .loading; return }
    switch column {
    case "Name":
      self = .name(path: item.path, directory: item.is_directory, highlights: highlights,
        sensitive: sensitive, fuzzy: fuzzy, offline: offline)
    case "Path":
      self = .path(item.path, highlights: highlights, sensitive: sensitive, root: root, offline: offline)
    case "Size": self = .size(item.is_directory ? nil : item.size)
    case "Created": self = .date(item.created)
    default: self = .date(item.modified)
    }
  }
}

/// Compute positions only for visible names. Use UTF-16 ranges from NSString
/// so emoji and decomposed filesystem names keep their original glyphs.
struct FuzzyHighlights: Equatable {
  var terms: [String] = []
  var fold = false

  func ranges(in text: NSString, sensitive: Bool) -> [NSRange] {
    guard !terms.isEmpty else { return [] }
    var options: NSString.CompareOptions = sensitive ? [] : [.caseInsensitive]
    if fold { options.insert(.diacriticInsensitive) }
    var ranges: [NSRange] = []
    for term in terms where !term.isEmpty {
      let exact = text.range(of: term, options: options)
      if exact.location != NSNotFound {
        ranges.append(exact)
        continue
      }
      var end = 0
      var matched = true
      for ch in term {
        let part = text.range(of: String(ch), options: options,
          range: NSRange(location: end, length: text.length - end))
        if part.location == NSNotFound { matched = false; break }
        end = NSMaxRange(part)
      }
      guard matched else { continue }
      let before = ranges.count
      for ch in term.reversed() {
        let part = text.range(of: String(ch), options: options.union(.backwards),
          range: NSRange(location: 0, length: end))
        if part.location == NSNotFound {
          ranges.removeSubrange(before...)
          break
        }
        ranges.append(part)
        end = part.location
      }
    }
    return ranges
  }
}

final class ResultCell: NSTableCellView {
  fileprivate var content: ResultCellContent?
  var awaitingIcon = false
  fileprivate var slideWidth: CGFloat? {
    didSet { if slideWidth != oldValue { needsLayout = true } }
  }
  private var lineHeight: CGFloat = 18
  private static let dateOnly: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    return formatter
  }()
  private var date: Date?
  private var dateIsCompact = false
  private var fullDateWidth: CGFloat = 0

  func setDate(_ value: UInt32?, formatter: DateFormatter) {
    date = value.map { Date(timeIntervalSince1970: Double($0)) }
    let full = date.map(formatter.string(from:)) ?? "—"
    // Files written seconds apart often have the same displayed minute.
    guard textField?.toolTip != full else { return }
    textField?.toolTip = full
    textField?.setAccessibilityValue(full)
    dateIsCompact = false
    textField?.stringValue = full
    fullDateWidth = textField?.intrinsicContentSize.width ?? 0
    needsLayout = true
  }

  private static let truncating: NSParagraphStyle = {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingMiddle
    return paragraph
  }()
  /// Builds attributed text only when a highlighted term occurs in the value.
  func setText(_ label: NSTextField, _ string: String, highlights: [String], sensitive: Bool,
    fuzzy: FuzzyHighlights = FuzzyHighlights()) {
    func plain() {
      if label.stringValue != string || label.objectValue is NSAttributedString {
        label.stringValue = string
      }
    }
    guard !highlights.isEmpty || !fuzzy.terms.isEmpty else { return plain() }
    let text = string as NSString
    var ranges = fuzzy.ranges(in: text, sensitive: sensitive)
    let options: NSString.CompareOptions = sensitive ? [] : [.caseInsensitive]
    for term in highlights where !term.isEmpty {
      var start = 0
      while start < text.length {
        let found = text.range(
          of: term, options: options,
          range: NSRange(location: start, length: text.length - start))
        if found.location == NSNotFound || found.length == 0 { break }
        ranges.append(found)
        start = NSMaxRange(found)
      }
    }
    guard !ranges.isEmpty else { return plain() }
    let value = NSMutableAttributedString(
      string: string,
      attributes: [
        .paragraphStyle: Self.truncating, .font: label.font ?? BrandType.native(14), .kern: 0,
        // Semantic colors follow dark mode and emphasized (selected) rows.
        .foregroundColor: label.textColor ?? .labelColor,
      ])
    for range in ranges {
      value.addAttribute(
        .backgroundColor, value: NSColor(BrandType.accent).withAlphaComponent(0.21), range: range)
    }
    if !label.attributedStringValue.isEqual(to: value) { label.attributedStringValue = value }
  }

  static func make(_ identifier: NSUserInterfaceItemIdentifier) -> ResultCell {
    let cell = ResultCell()
    cell.identifier = identifier
    let label = NSTextField(labelWithString: "")
    label.lineBreakMode = .byTruncatingMiddle
    if identifier.rawValue != "Name" { label.textColor = .secondaryLabelColor }
    if identifier.rawValue != "Name" && identifier.rawValue != "Path" {
      // Numbers and dates align on their right edge, as in Finder.
      label.alignment = .right
    }
    cell.addSubview(label)
    cell.textField = label
    cell.setLabelFont(BrandType.native(identifier.rawValue == "Name" ? 14 : 13))
    if identifier.rawValue == "Name" {
      let image = NSImageView()
      image.setAccessibilityElement(false)
      cell.addSubview(image)
      cell.imageView = image
    }
    return cell
  }

  func setLabelFont(_ font: NSFont) {
    guard let label = textField else { return }
    label.font = font
    label.maximumNumberOfLines = 1
    label.cell?.usesSingleLineMode = true
    label.cell?.wraps = false
    lineHeight = ceil(label.intrinsicContentSize.height)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let scale = window?.backingScaleFactor ?? 1
    func centered(_ height: CGFloat) -> CGFloat {
      ((bounds.midY - height / 2) * scale).rounded() / scale
    }
    let iconWidth: CGFloat = imageView == nil ? 0 : FileIcons.side
    imageView?.frame = CGRect(x: 3, y: centered(iconWidth), width: iconWidth, height: iconWidth)
    let leading: CGFloat = iconWidth == 0 ? 5 : 27
    let width = min(slideWidth ?? bounds.width, bounds.width)
    let inset = textField?.alignment == .right ? bounds.width - width : 0
    let frame = CGRect(x: leading + inset, y: centered(lineHeight),
      width: max(0, width - leading - 5), height: lineHeight)
    if textField?.frame != frame { textField?.frame = frame }
    if let date, let label = textField, let full = label.toolTip {
      let compact = label.frame.width < fullDateWidth
      if dateIsCompact != compact {
        dateIsCompact = compact
        label.stringValue = compact ? Self.dateOnly.string(from: date) : full
      }
    }
  }
  var representedPath: String? {
    if case let .name(path, _, _, _, _, _) = content { return path }
    return identifier?.rawValue == "Name" ? textField?.toolTip : nil
  }
}

/// One binding contract for the AppKit window and the SwiftUI table host.
final class ResultRenderer {
  weak var table: NSTableView?
  private let rowAt: (Int) -> Row?
  private let icons = FileIcons()

  init(table: NSTableView?, rowAt: @escaping (Int) -> Row?) {
    self.table = table
    self.rowAt = rowAt
  }

  // Resolved selection paths remain authoritative after cache eviction. An
  // explicit directory hint avoids probing thousands of paths on the main thread.
  func dragItems(paths: [String], indices: IndexSet, origin: NSPoint) -> [NSDraggingItem] {
    guard paths.count == indices.count, !paths.contains("") else { return [] }
    let frame = NSRect(origin: origin, size: NSSize(width: 24, height: 24))
    return zip(indices, paths).map { index, path in
      let row = rowAt(index)
      let directory = row?.path == path && row?.is_directory == true
      let url = URL(fileURLWithPath: path, isDirectory: directory)
      let item = NSDraggingItem(pasteboardWriter: url as NSURL)
      item.setDraggingFrame(frame, contents: directory ? FileIcons.folderPlaceholder : FileIcons.filePlaceholder)
      return item
    }
  }

  @discardableResult
  func configure(_ cell: ResultCell, row item: Row?, column: NSUserInterfaceItemIdentifier,
    highlights: [String], sensitive: Bool, fuzzy: FuzzyHighlights, root: String, offline: Bool) -> Bool {
    let content = ResultCellContent(item, column: column.rawValue, highlights: highlights,
      sensitive: sensitive, offline: offline, fuzzy: fuzzy, root: root)
    let changed = cell.content != content
    if case .name = content, let item, changed || cell.awaitingIcon {
      icon(item, offline: offline, cell: cell)
    }
    guard changed, let label = cell.textField else { return false }
    cell.content = content
    switch content {
    case .loading:
      if column.rawValue == "Modified" || column.rawValue == "Created" {
        cell.setDate(nil, formatter: Self.dates)
      }
      label.toolTip = nil
      cell.awaitingIcon = false
      cell.imageView?.image = nil
      label.stringValue = column.rawValue == "Name" ? "正在载入…" : ""
    case let .name(path, _, highlights, sensitive, fuzzy, offline):
      label.toolTip = path
      cell.setText(label, DisplayPath.name(path, offline: offline),
        highlights: highlights, sensitive: sensitive, fuzzy: fuzzy)
    case let .path(path, highlights, sensitive, root, offline):
      let parent = DisplayPath.parent(path, offline: offline)
      let display = DisplayPath.readable(parent, root: root, offline: offline)
      label.toolTip = parent
      cell.setText(label, display, highlights: highlights, sensitive: sensitive)
    case let .size(bytes):
      let text = bytes.map(Self.sizes.string(fromByteCount:)) ?? "—"
      if label.stringValue != text { label.stringValue = text }
    case let .date(time):
      cell.setDate(time, formatter: Self.dates)
    }
    return true
  }
  private static let sizes: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter
  }()
  private static let dates: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter
  }()
  private func icon(_ row: Row, offline: Bool, cell: ResultCell) {
    let ready = icons.image(row, offline: offline) { [weak self] in self?.iconLoaded() }
    cell.awaitingIcon = ready == nil
    let image = ready ?? (row.is_directory ? FileIcons.folderPlaceholder : FileIcons.filePlaceholder)
    if cell.imageView?.image !== image { cell.imageView?.image = image }
  }
  private var iconRefreshScheduled = false
  /// Icon services often finish a whole viewport at once. Revisit bound names once per turn.
  private func iconLoaded() {
    guard !iconRefreshScheduled else { return }
    iconRefreshScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.iconRefreshScheduled = false
      guard let table = self.table else { return }
      let column = table.column(withIdentifier: .init("Name"))
      guard column >= 0 else { return }
      // AppKit can promote a prefetched row without calling the data source again.
      table.enumerateAvailableRowViews { view, index in
        guard let cell = view.view(atColumn: column) as? ResultCell, cell.awaitingIcon,
          case let .name(path, directory, _, _, _, offline) = cell.content,
          let row = self.rowAt(index), row.path == path, row.is_directory == directory
        else { return }
        self.icon(row, offline: offline, cell: cell)
      }
    }
  }
}

final class ResultsView: NSTableView {
  /// Returns true if AppKit will rebind all visible cells on its own.
  @discardableResult
  func updateRowCount(_ newCount: Int) -> Bool {
    let oldCount = numberOfRows
    guard oldCount != newCount else { return false }
    // Preserve bound cells for ordinary edits. AppKit's row-count notification
    // walks deleted indices much more slowly than appended ones. Cap each side
    // independently, then pay only for a fresh viewport on very large changes.
    if oldCount > 0, newCount > 0, (-98_304...262_144).contains(newCount - oldCount) {
      noteNumberOfRowsChanged()
      return false
    }
    reloadData()
    return true
  }

  var firstDraw: ((UInt64) -> Void)?
  var resultGeneration: UInt64 = 0
  var fileAction: ((String) -> Void)?
  var focusSearch: (() -> Void)?
  var canDrag: ((IndexSet, NSPoint) -> Bool)?
  /// Reports keyboard focus so file commands in the menu bar apply only to results.
  var focusChanged: ((Bool) -> Void)?
  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted { focusChanged?(true) }
    return accepted
  }
  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted { focusChanged?(false) }
    return accepted
  }
  override func canDragRows(with rowIndexes: IndexSet, at mouseDownPoint: NSPoint) -> Bool {
    canDrag?(rowIndexes, mouseDownPoint) ?? false
  }
  var frameTimes: [Double] = []
  var recordDrawIntervals = false
  var previousDraw = 0.0
  /// Set while a result generation's first draw has not been reported.
  var awaitingFirstDraw = false
  private var queuedDraw: UInt64?
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    if recordDrawIntervals {
      let now = ProcessInfo.processInfo.systemUptime
      if previousDraw > 0 { frameTimes.append((now - previousDraw) * 1000) }
      previousDraw = now
    }
    guard awaitingFirstDraw, queuedDraw != resultGeneration else { return }
    let drawnGeneration = resultGeneration
    queuedDraw = drawnGeneration
    DispatchQueue.main.async { [weak self] in
      guard let self, self.queuedDraw == drawnGeneration else { return }
      self.queuedDraw = nil
      self.firstDraw?(drawnGeneration)
    }
  }
  /// The file action for a key press in the results. Command-Shift-C and the menu's
  /// Option-Command-C both copy paths, even when that menu item is disabled.
  static func fileCommand(for event: NSEvent) -> String? {
    let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
    if flags.contains(.control) { return nil }
    if flags.contains(.command) {
      let key = event.charactersIgnoringModifiers?.lowercased()
      if key == "c" { return flags == .command ? "copy" : "paths" }
      // Disabled Open Index and Rescan commands must not fall through to file actions.
      guard flags == .command else { return nil }
      if key == "o" { return "open" }
      if key == "r" { return "reveal" }
      return nil
    }
    guard !flags.contains(.option) else { return nil }
    if (event.keyCode == 36 || event.keyCode == 76) && !flags.contains(.shift) { return "open" }
    return [UInt16(49): "preview", 120: "rename", 100: "trash", 101: "terminal"][event.keyCode]
  }
  override func keyDown(with event: NSEvent) {
    if let command = Self.fileCommand(for: event) {
      if command == "preview" && event.isARepeat { return }
      fileAction?(command)
      return
    }
    if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
      if event.keyCode == 126 && selectedRow == 0 && !event.modifierFlags.contains(.shift) {
        deselectAll(nil)
        focusSearch?()
        return
      }
    }
    super.keyDown(with: event)
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let row = row(at: convert(event.locationInWindow, from: nil))
    guard row >= 0 else { return nil }
    window?.makeFirstResponder(self)
    if !selectedRowIndexes.contains(row) {
      selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
    return super.menu(for: event)
  }
  @objc func copy(_ sender: Any?) { fileAction?("copy") }

}

@available(macOS 14, *)
struct ResultsTable: NSViewRepresentable {
  /// Column identifiers and default widths, in their initial display order.
  static let columns: [(name: String, width: CGFloat)] = [
    ("Name", 242), ("Path", 278), ("Size", 88), ("Modified", 145), ("Created", 145),
  ]
  let model: Model
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.slidingTableWidth) private var slidingTableWidth
  func makeCoordinator() -> Coordinator { Coordinator(model) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    let table = ResultsView()
    table.rowHeight = model.prefs.compactRows ? 23 : 32
    table.usesAutomaticRowHeights = false
    table.style = .inset
    table.usesAlternatingRowBackgroundColors = false
    table.allowsMultipleSelection = true
    // Preserve user column widths. The last visible column absorbs the remaining space.
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    for (name, width) in Self.columns {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
      column.title = ["Name":"名称","Path":"位置","Size":"大小","Modified":"修改日期","Created":"创建日期"][name] ?? name
      column.headerCell.font = BrandType.native(12, .medium)
      column.width = model.prefs.tableColumns[name] ?? width
      column.minWidth = name == "Name" || name == "Path" ? 120 : 72
      let hidden = model.prefs.hiddenColumns
      column.isHidden = name != "Name" && hidden.contains(name)
      table.addTableColumn(column)
    }
    table.dataSource = context.coordinator
    table.delegate = context.coordinator
    table.target = context.coordinator
    table.doubleAction = #selector(Coordinator.openSelected)
    table.fileAction = { [weak coordinator = context.coordinator] in
      coordinator?.actions.perform($0)
    }
    table.canDrag = { [weak coordinator = context.coordinator, weak table] indices, point in
      guard let table = table else { return false }
      return coordinator?.canDrag(table, indices: indices, point: point) ?? false
    }
    table.focusSearch = { [weak model] in model?.focusSearch() }
    let menu = NSMenu()
    let groups: [[(String, String, String)]] = [
      [("打开", "open", "arrow.up.forward.app"), ("在访达中显示", "reveal", "folder"),
       ("打开方式…", "openWith", "square.and.arrow.up"), ("快速查看", "preview", "eye")],
      [("拷贝文件", "copy", "doc.on.doc"), ("拷贝路径", "paths", "link"),
       ("拷贝文件名", "names", "textformat"), ("拷贝到…", "copyTo", "doc.on.doc"), ("移到…", "moveTo", "arrow.right.to.line")],
      [("重命名…", "rename", "pencil"), ("在终端打开", "terminal", "terminal"),
       ("在 Double Commander 中显示", "commander", "rectangle.split.2x1")],
      [("隐藏搜索结果", "omit", "eye.slash"), ("移到废纸篓", "trash", "trash")],
    ]
    for group in groups {
      if !menu.items.isEmpty { menu.addItem(.separator()) }
      for (title, action, symbol) in group {
        let item = menu.addItem(
          withTitle: title, action: #selector(Coordinator.menuAction(_:)), keyEquivalent: "")
        item.representedObject = action
        item.target = context.coordinator
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      }
    }
    table.menu = menu
    // Column layout belongs to the header, as in Finder.
    let headerMenu = NSMenu()
    for column in table.tableColumns where column.identifier.rawValue != "Name" {
      let item = headerMenu.addItem(withTitle: column.title, action: #selector(Coordinator.menuAction(_:)), keyEquivalent: "")
      item.target = context.coordinator; item.representedObject = "column." + column.identifier.rawValue
      item.state = column.isHidden ? .off : .on
    }
    headerMenu.addItem(.separator())
    let density = headerMenu.addItem(withTitle: "紧凑行距", action: #selector(Coordinator.menuAction(_:)), keyEquivalent: "")
    density.target = context.coordinator; density.representedObject = "density"
    density.state = table.rowHeight < 30 ? .on : .off
    let reset = headerMenu.addItem(
      withTitle: "重置列宽", action: #selector(Coordinator.menuAction(_:)),
      keyEquivalent: "")
    reset.representedObject = "columns"
    reset.target = context.coordinator
    table.headerView?.menu = headerMenu
    table.setDraggingSourceOperationMask(.copy, forLocal: false)
    table.focusChanged = { [weak model] focused in
      if model?.resultsFocused != focused { model?.resultsFocused = focused }
    }
    table.firstDraw = { [weak model, weak table] in
      model?.drew($0)
      table?.awaitingFirstDraw = model?.pendingDraw != nil
    }
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    context.coordinator.table = table
    context.coordinator.renderer.table = table
    model.actions.preview.table = table
    context.coordinator.updateSortIndicator()
    scroll.contentView.postsFrameChangedNotifications = true
    context.coordinator.resizeObserver = NotificationCenter.default.addObserver(
      forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main
    ) { [weak coordinator = context.coordinator] _ in
      coordinator?.fitColumns()
    }
    scroll.contentView.postsBoundsChangedNotifications = true
    context.coordinator.scrollObserver = NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
    ) { [weak coordinator = context.coordinator] _ in
      coordinator?.visibleRowsChanged()
    }
    model.tableAction = { [weak coordinator = context.coordinator] in coordinator?.navigate($0) }
    model.tableUpdate = { [weak coordinator = context.coordinator] in
      coordinator?.update(drawVisibleResults: true)
    }
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    if #available(macOS 26, *), let table = context.coordinator.table {
      let background: NSColor = reduceTransparency ? .controlBackgroundColor : .clear
      if table.backgroundColor != background { table.backgroundColor = background }
      if scroll.drawsBackground != reduceTransparency { scroll.drawsBackground = reduceTransparency }
    }
    context.coordinator.setSlidingTable(width: slidingTableWidth)
    context.coordinator.update()
  }

  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSDraggingSource, NSMenuItemValidation {
    let model: Model
    weak var table: ResultsView?
    var generation: UInt64 = 0
    var revision: UInt64 = .max
    let renderer: ResultRenderer
    let actions: FileActions
    var suppressSelection = false
    private var lastViewport = NSRange(location: NSNotFound, length: 0)
    private var viewportGeneration: UInt64?
    private var pageCheckScheduled = false

    private func scheduleViewportPages() {
      guard !pageCheckScheduled else { return }
      pageCheckScheduled = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.pageCheckScheduled = false
        if let table = self.table { self.model.ensureViewport(table.rows(in: table.visibleRect)) }
      }
    }
    func visibleRowsChanged(_ measured: NSRange? = nil) {
      guard let table else { return }
      let range = measured ?? table.rows(in: table.visibleRect)
      guard range.location != NSNotFound,
        range != lastViewport || viewportGeneration != model.displayedGeneration else { return }
      lastViewport = range
      viewportGeneration = model.displayedGeneration
      model.ensureViewport(range)
      model.scheduleVisibleMetadata()
    }
    var scrollObserver: NSObjectProtocol?
    var resizeObserver: NSObjectProtocol?
    private var lastWidth: CGFloat = 0
    private var uncompressedWidth: CGFloat?
    private var adjustingWidths = false
    private var slidingWidth: CGFloat?
    private var slideTextWidths: [NSUserInterfaceItemIdentifier: CGFloat] = [:]

    // Lay out text for the narrower endpoint once. Headers and cells travel
    // together, without clipping the extension or re-truncating text per frame.
    func setSlidingTable(width: CGFloat?) {
      guard width != slidingWidth, let table, let scroll = table.enclosingScrollView else { return }
      slidingWidth = width
      slideTextWidths.removeAll(keepingCapacity: true)
      if let width {
        let viewport = floor(width - (scroll.bounds.width - scroll.contentView.bounds.width))
        for (column, target) in fittedColumns(table, width: viewport).targets {
          slideTextWidths[column.identifier] = target
        }
      }
      table.enumerateAvailableRowViews { [slideTextWidths] row, _ in
        for column in 0..<row.numberOfColumns {
          guard let cell = row.view(atColumn: column) as? ResultCell, let id = cell.identifier else { continue }
          cell.slideWidth = slideTextWidths[id]
        }
      }
    }

    private func fittedColumns(_ table: ResultsView, width: CGFloat)
      -> (targets: [(NSTableColumn, CGFloat)], preferredWidth: CGFloat)
    {
      let columns = table.tableColumns.filter { !$0.isHidden }
      let usable = width - CGFloat(columns.count) * table.intercellSpacing.width - 20
      var available = usable
      var flexible: CGFloat = 0
      let targets = columns.map { column -> (NSTableColumn, CGFloat, CGFloat) in
        let name = column.identifier.rawValue
        let standard = ResultsTable.columns.first { $0.name == name }?.width ?? column.width
        let desired = max(column.minWidth, model.prefs.tableColumns[name] ?? standard)
        let floor = min(desired, max(column.minWidth, name == "Name" ? 140 : (name == "Size" ? 72 : 96)))
        available -= floor
        flexible += desired - floor
        return (column, floor, desired)
      }
      let scale = min(1, max(0, available / max(1, flexible)))
      var remaining = usable
      let fitted = targets.map { column, minimum, desired in
        let target = scale == 1 ? desired : floor(minimum + (desired - minimum) * scale)
        let fittedWidth = column === columns.last ? max(column.minWidth, remaining) : target
        remaining -= fittedWidth
        return (column, fittedWidth)
      }
      return (fitted, width - available + flexible)
    }

    func fitColumns(reset: Bool = false) {
      guard !adjustingWidths, let table, let clip = table.enclosingScrollView?.contentView else { return }
      let width = floor(clip.bounds.width)
      guard width > 0, width != lastWidth || reset else { return }
      lastWidth = width
      // AppKit already tracks the trailing fill column above this threshold.
      if !reset, let uncompressedWidth, width >= uncompressedWidth { return }
      let fit = fittedColumns(table, width: width)
      guard !fit.targets.isEmpty else { return }
      uncompressedWidth = width >= fit.preferredWidth ? fit.preferredWidth : nil
      adjustingWidths = true
      let batch = slidingWidth != nil
      if batch { table.beginUpdates() }
      defer {
        if batch { table.endUpdates() }
        adjustingWidths = false
      }
      for (column, target) in fit.targets.dropLast() where column.width != target {
        column.width = target
      }
      table.sizeLastColumnToFit()
    }
    private var displayedSort: (key: String, ascending: Bool)?
    var columnSave: DispatchWorkItem?
    init(_ model: Model) {
      self.model = model
      actions = model.actions
      renderer = ResultRenderer(table: nil) { [weak model] in model?.rows[$0] }
    }
    deinit {
      if let observer = scrollObserver { NotificationCenter.default.removeObserver(observer) }
      if let observer = resizeObserver { NotificationCenter.default.removeObserver(observer) }
    }
    func update(drawVisibleResults: Bool = false) {
      guard let table = table else { return }
      updateSortIndicator()
      guard revision != model.revision else { return }
      let replaced = generation != model.displayedGeneration
      generation = model.displayedGeneration
      table.resultGeneration = generation
      revision = model.revision
      suppressSelection = true
      defer { suppressSelection = false }
      if replaced && !model.backgroundResult && table.selectedRow >= 0 { table.deselectAll(nil) }
      let oldCount = table.numberOfRows
      var redrawTable = !model.backgroundResult || oldCount != model.total
      let reloaded = table.updateRowCount(model.total)
      if replaced && !model.backgroundResult && model.total > 0 && table.visibleRect.minY > 0 {
        table.scrollRowToVisible(0)
      }
      if let restored = model.restoredSelection {
        let selection = restored.intersection(IndexSet(integersIn: 0..<model.total))
        if selection != table.selectedRowIndexes {
          table.selectRowIndexes(selection, byExtendingSelection: false)
          redrawTable = true
        }
        model.restoredSelection = nil
      }
      let damage: NSRect
      if reloaded {
        // After reloadData, AppKit asks for each visible cell with the new generation.
        // Keep the viewport warm without binding the same cells a second time.
        model.dirtyRows.removeAll()
        visibleRowsChanged()
        damage = .null
      } else {
        damage = updateCells(table, replaced: replaced, trackDamage: replaced && !redrawTable)
      }
      guard replaced else { return }
      if redrawTable {
        table.needsDisplay = true
      } else if !damage.isNull {
        table.setNeedsDisplay(damage)
      } else {
        // This background result is already on screen. There is no first draw to time.
        model.pendingDraw = nil
      }
      table.awaitingFirstDraw = model.pendingDraw != nil
      // Only the direct foreground reply can draw now. SwiftUI layout, page
      // fills and background refreshes keep their coalesced AppKit pass.
      if drawVisibleResults, !model.backgroundResult, !table.inLiveResize,
        table.window?.isKeyWindow == true, !table.isHiddenOrHasHiddenAncestor {
        table.displayIfNeeded(table.visibleRect)
      }
    }
    private func updateCells(_ table: ResultsView, replaced: Bool, trackDamage: Bool) -> NSRect {
      let dirty = model.dirtyRows
      model.dirtyRows = IndexSet()
      let viewport = table.visibleRect
      let range = table.rows(in: viewport)
      guard range.location != NSNotFound && range.location < model.total else { return .null }
      let visible = range.location..<min(NSMaxRange(range), model.total)
      visibleRowsChanged(range)
      // Check prefetched cells too: AppKit can scroll them into view without
      // asking its delegate for a new view.
      var damage = NSRect.null
      let columns = table.tableColumns
      table.enumerateAvailableRowViews { rowView, row in
        guard row < model.total, replaced || dirty.contains(row) else { return }
        for (column, descriptor) in columns.enumerated() {
          guard let cell = rowView.view(atColumn: column) as? ResultCell else { continue }
          let changed = configure(cell, column: descriptor.identifier, row: row)
          if trackDamage && changed && visible.contains(row) {
            let frame = table.frameOfCell(atColumn: column, row: row).intersection(viewport)
            if !frame.isEmpty { damage = damage.union(frame) }
          }
        }
      }
      return damage
    }
    func numberOfRows(in tableView: NSTableView) -> Int { model.total }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
      -> NSView?
    {
      let column = tableColumn!.identifier
      let cell =
        (tableView.makeView(withIdentifier: column, owner: self) as? ResultCell)
        ?? ResultCell.make(column)
      cell.slideWidth = slideTextWidths[column]
      configure(cell, column: column, row: row)
      return cell
    }
    @discardableResult
    private func configure(_ cell: ResultCell, column: NSUserInterfaceItemIdentifier, row: Int) -> Bool {
      let item = model.rows[row]
      // A rapid scroll can configure four columns for each missing row in the same turn.
      // Resolve the latest viewport once after AppKit has finished laying it out.
      if item == nil { scheduleViewportPages() }
      return renderer.configure(cell, row: item, column: column, highlights: model.highlights,
        sensitive: model.displayedSensitive, fuzzy: model.fuzzyHighlights, root: model.root, offline: model.offlineCatalog)
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
      guard !suppressSelection, let table = table else { return }
      model.selectionChanged(table.selectedRowIndexes)
    }
    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
      let key = Preferences.sortColumns[tableColumn.identifier.rawValue]!
      model.sort(by: key)
      updateSortIndicator()
    }
    func updateSortIndicator() {
      guard let table = table else { return }
      guard displayedSort?.key != model.sortKey || displayedSort?.ascending != model.sortAscending else { return }
      displayedSort = (model.sortKey, model.sortAscending)
      var sortedColumn: NSTableColumn?
      for column in table.tableColumns {
        let selected = Preferences.sortColumns[column.identifier.rawValue] == model.sortKey
        let image = selected ? NSImage(named: model.sortAscending
          ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil
        table.setIndicatorImage(image, in: column)
        if selected { sortedColumn = column }
      }
      table.highlightedTableColumn = sortedColumn
    }
    func tableViewColumnDidMove(_ notification: Notification) {
      uncompressedWidth = nil
    }
    func tableViewColumnDidResize(_ notification: Notification) {
      // As the sidebar slides, AppKit continually resizes the trailing fill column.
      // Only edits made through the header should become saved column widths.
      guard !adjustingWidths, let table,
        let index = table.headerView?.resizedColumn, table.tableColumns.indices.contains(index)
      else { return }
      let column = table.tableColumns[index]
      guard model.prefs.tableColumns[column.identifier.rawValue] != column.width else { return }
      uncompressedWidth = nil
      model.prefs.tableColumns[column.identifier.rawValue] = column.width
      saveTablePreferences()
    }
    private func saveTablePreferences() {
      // Resizing posts many notifications per drag; write once it settles.
      columnSave?.cancel()
      let work = DispatchWorkItem { [weak model] in
        guard let model = model else { return }
        do { try model.prefs.save() } catch { model.error = error.localizedDescription }
      }
      columnSave = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
    func canDrag(
      _ tableView: NSTableView, indices rowIndexes: IndexSet, point mouseDownPoint: NSPoint
    ) -> Bool {
      guard !model.offlineCatalog, model.rowsBelongToCurrentIndex,
        !rowIndexes.isEmpty, generation == model.displayedGeneration else { return false }
      if rowIndexes.allSatisfy({ model.rows[$0] != nil }) { return true }
      guard let event = NSApp.currentEvent, rowIndexes == tableView.selectedRowIndexes else { return false }
      let ticket = generation
      model.resolveSelection { [weak self, weak tableView] paths in
        guard let self = self, let table = tableView, NSEvent.pressedMouseButtons & 1 != 0,
          self.generation == ticket, !self.model.offlineCatalog,
          table.selectedRowIndexes == rowIndexes, paths.count == rowIndexes.count
        else { return }
        let items = self.renderer.dragItems(paths: paths, indices: rowIndexes, origin: mouseDownPoint)
        guard !items.isEmpty else { return }
        table.beginDraggingSession(with: items, event: event, source: self)
      }
      return false
    }
    func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation { .copy }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int)
      -> NSPasteboardWriting?
    {
      guard !model.offlineCatalog, model.rowsBelongToCurrentIndex,
        generation == model.displayedGeneration, let row = model.rows[row] else { return nil }
      return URL(fileURLWithPath: row.path, isDirectory: row.is_directory) as NSURL
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
      guard let action = menuItem.representedObject as? String else { return true }
      if action.hasPrefix("column.") || action == "density" || action == "columns" { return true }
      guard let table, table.numberOfSelectedRows > 0 else { return false }
      if model.offlineCatalog { return ["paths", "names", "omit"].contains(action) }
      return true
    }
    @objc func menuAction(_ sender: NSMenuItem) {
      guard let action = sender.representedObject as? String else { return }
      if action.hasPrefix("column."), let table, let col = table.tableColumn(withIdentifier: .init(String(action.dropFirst(7)))) {
        col.isHidden.toggle(); sender.state = col.isHidden ? .off : .on
        fitColumns(reset: true)
        model.prefs.hiddenColumns = table.tableColumns.filter(\.isHidden).map { $0.identifier.rawValue }
        model.scheduleVisibleMetadata()
        saveTablePreferences()
      } else if action == "density", let table {
        let compact = table.rowHeight >= 30
        table.rowHeight = compact ? 23 : 32; sender.state = compact ? .on : .off
        model.prefs.compactRows = compact
        saveTablePreferences()
      } else if action == "columns" {
        model.prefs.tableColumns.removeAll()
        for (name, width) in ResultsTable.columns {
          table?.tableColumn(withIdentifier: .init(name))?.width = width
        }
        fitColumns(reset: true)
        saveTablePreferences()
      } else {
        actions.perform(action)
      }
    }
    @objc func openSelected() { actions.perform("open") }
    func navigate(_ action: String) {
      guard let table = table, model.total > 0 else { return }
      let next =
        action == "up" ? max(0, table.selectedRow - 1) : min(model.total - 1, table.selectedRow + 1)
      table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
      table.scrollRowToVisible(next)
      model.ensureViewport(table.rows(in: table.visibleRect))
      table.window?.makeFirstResponder(table)
    }
  }
}
