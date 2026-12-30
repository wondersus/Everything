import AppKit

/// Search and table stay attached while the category list collapses into the title menu.
final class ClassicWorkspace: NSView {
  let input = QueryInputView(symbol: "magnifyingglass")
  let sidebar = ClassicSidebar()
  let title = NSButton()
  let source = NSTextField(labelWithString: "这台 Mac")
  let warning = NSButton()
  let folder = ClassicSearchButton(symbol: "folder", label: "仅显示文件夹")
  let fuzzy = ClassicSearchButton(symbol: "text.magnifyingglass", label: "模糊搜索")
  let options = ClassicSearchButton(symbol: "line.3.horizontal.decrease", label: "匹配选项")
  let display = NSButton()
  let helpButton = NSButton()
  let emptyAction = NSButton(title: "查看全部文件", target: nil, action: nil)
  let status = NSTextField(labelWithString: "正在准备搜索…")
  let timing = NSTextField(labelWithString: "")
  let privacy = NSButton(title: "搜索范围", target: nil, action: nil)
  let retry = NSButton(title: "重新扫描", target: nil, action: nil)
  let scroll = NSScrollView()
  private let empty = NSStackView()
  private let emptyTitle = NSTextField(labelWithString: "")
  private let emptyDetail = NSTextField(labelWithString: "")
  private let brandName = NSTextField(labelWithString: AppProfile.displayName)
  private let divider = NSBox()
  private let header = NSVisualEffectView()
  private var leading: NSLayoutConstraint!
  private var titleLeading: NSLayoutConstraint!
  private var brandWidth: NSLayoutConstraint!
  private var wordmarkWidth: CGFloat { min(97, ceil(brandName.intrinsicContentSize.width)) }
  private var compact: Bool?
  static let sidebarWidth: CGFloat = 186

  override init(frame: NSRect) {
    super.init(frame: frame)
    let brand = NSImageView()
    brand.image = Bundle.main.image(forResource: "Brand-64") ?? NSApp.applicationIconImage
    brand.imageScaling = .scaleProportionallyUpOrDown
    brand.setAccessibilityElement(false)
    let iconSize: CGFloat = 36
    brandName.font = BrandType.native(BrandType.wordmarkSize(iconSize: iconSize, standard: 17), .bold)
    brandName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    Self.iconButton(warning, "exclamationmark.circle", "完全磁盘访问权限提醒")
    warning.contentTintColor = NSColor(BrandType.accent)
    warning.setAccessibilityIdentifier("full-disk-access-reminder")
    let identity = NSStackView(views: [brand, brandName, warning])
    identity.spacing = 5
    identity.alignment = .centerY
    identity.detachesHiddenViews = false
    identity.setCustomSpacing(3, after: brand)
    Self.iconButton(display, "gearshape", "显示与搜索设置")
    Self.iconButton(helpButton, "questionmark.circle", "搜索语法与示例（⌘/）")
    title.isBordered = false
    title.font = BrandType.native(23, .bold)
    title.setContentHuggingPriority(.required, for: .horizontal)
    title.contentTintColor = .labelColor
    title.imagePosition = .imageTrailing
    title.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
    title.toolTip = "切换搜索分类"
    source.font = BrandType.native(12, .medium)
    source.textColor = .secondaryLabelColor
    source.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    source.lineBreakMode = .byTruncatingMiddle
    source.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let heading = NSStackView(views: [title, source, spacer, helpButton, display])
    heading.alignment = .centerY
    heading.distribution = .fill
    heading.spacing = 10
    heading.setCustomSpacing(6, after: helpButton)
    folder.setButtonType(.pushOnPushOff)
    folder.alternateImage = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
    fuzzy.setButtonType(.pushOnPushOff)
    fuzzy.toolTip = "模糊搜索（⌥⌘F） · 搜「海记」可匹配「海岸笔记」"
    input.editor.setAccessibilityLabel("搜索文件")
    input.prompt.textColor = .secondaryLabelColor
    input.setContentHuggingPriority(.defaultLow, for: .horizontal)
    input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let search = NSStackView(views: [input, folder, fuzzy, options])
    search.alignment = .centerY
    search.distribution = .fill
    search.spacing = 8
    header.material = .headerView
    header.blendingMode = .withinWindow
    header.state = .followsWindowActiveState
    divider.boxType = .separator
    let line = NSBox()
    line.boxType = .separator
    let bottom = NSBox()
    bottom.boxType = .separator
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    scroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let symbol = NSImageView()
    symbol.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
    symbol.symbolConfiguration = .init(pointSize: 26, weight: .regular)
    symbol.contentTintColor = .tertiaryLabelColor
    symbol.setAccessibilityElement(false)
    empty.orientation = .vertical
    empty.alignment = .centerX
    empty.spacing = 7
    emptyTitle.font = BrandType.native(15, .medium)
    emptyDetail.font = BrandType.native(13)
    emptyDetail.textColor = .secondaryLabelColor
    emptyAction.bezelStyle = .rounded
    for item in [symbol, emptyTitle, emptyDetail, emptyAction] { empty.addArrangedSubview(item) }
    empty.isHidden = true
    retry.isHidden = true
    retry.bezelStyle = .rounded
    privacy.isBordered = false
    privacy.image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil)
    privacy.imagePosition = .imageLeading
    privacy.toolTip = "选择要加入本机索引的目录"
    privacy.font = BrandType.native(12, .medium)
    privacy.setContentHuggingPriority(.required, for: .horizontal)
    privacy.setContentCompressionResistancePriority(.required, for: .horizontal)
    privacy.alignment = .left
    status.setAccessibilityLabel("搜索状态")
    status.setContentHuggingPriority(.defaultLow, for: .horizontal)
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for label in [status, timing] {
      label.lineBreakMode = .byTruncatingTail
      label.textColor = .secondaryLabelColor
      label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    }
    timing.toolTip = "最近一次查询和排序耗时"
    timing.setContentHuggingPriority(.required, for: .horizontal)
    let footer = NSStackView(views: [privacy, retry, status, timing])
    status.alignment = .right
    footer.alignment = .centerY
    footer.distribution = .fill
    footer.spacing = 13
    for view in [sidebar, header, divider, identity, heading, search, line, scroll, empty, bottom, footer] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    leading = header.leadingAnchor.constraint(equalTo: leadingAnchor)
    titleLeading = heading.leadingAnchor.constraint(equalTo: header.leadingAnchor)
    brandWidth = brandName.widthAnchor.constraint(equalToConstant: wordmarkWidth)
    brandWidth.priority = .defaultHigh
    NSLayoutConstraint.activate([
      sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
      sidebar.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),
      sidebar.topAnchor.constraint(equalTo: topAnchor), sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
      divider.widthAnchor.constraint(equalToConstant: 1), divider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
      divider.topAnchor.constraint(equalTo: topAnchor), divider.bottomAnchor.constraint(equalTo: bottomAnchor),
      header.topAnchor.constraint(equalTo: topAnchor), leading, header.trailingAnchor.constraint(equalTo: trailingAnchor),
      heading.topAnchor.constraint(equalTo: topAnchor, constant: 31),
      titleLeading, heading.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      heading.heightAnchor.constraint(equalToConstant: 33),
      identity.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      identity.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
      brand.widthAnchor.constraint(equalToConstant: iconSize), brand.heightAnchor.constraint(equalToConstant: iconSize), brandWidth,
      search.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 17),
      search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -17),
      search.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
      search.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -13),
      input.widthAnchor.constraint(greaterThanOrEqualToConstant: 164),
      input.heightAnchor.constraint(equalToConstant: QueryInputView.height),
      line.topAnchor.constraint(equalTo: header.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
      scroll.topAnchor.constraint(equalTo: line.bottomAnchor), scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor),
      empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
      empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor, constant: 12),
      bottom.heightAnchor.constraint(equalToConstant: 1), bottom.bottomAnchor.constraint(equalTo: footer.topAnchor),
      footer.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
      footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      footer.heightAnchor.constraint(equalToConstant: 36), footer.bottomAnchor.constraint(equalTo: bottomAnchor),
      privacy.heightAnchor.constraint(equalToConstant: 26),
    ])
    for item in [line, scroll, bottom] {
      item.leadingAnchor.constraint(equalTo: header.leadingAnchor).isActive = true
      item.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
    }
    adapt(to: frame.width)
    input.editor.focusChanged = { [weak self] _ in self?.input.needsDisplay = true }
    input.drawSearchBackground = true
  }

  required init?(coder: NSCoder) { nil }

  private static func iconButton(_ button: NSButton, _ symbol: String, _ label: String) {
    button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.toolTip = label
    button.setAccessibilityLabel(label)
    button.widthAnchor.constraint(equalToConstant: 26).isActive = true
    button.heightAnchor.constraint(equalToConstant: 26).isActive = true
  }

  override func setFrameSize(_ size: NSSize) {
    if leading != nil { adapt(to: size.width) }
    super.setFrameSize(size)
  }

  private func adapt(to width: CGFloat) {
    let narrow = width < 738
    if timing.isHidden != (width < 560) { timing.isHidden = width < 560 }
    guard compact != narrow else { return }
    compact = narrow
    sidebar.isHidden = narrow
    divider.isHidden = narrow
    brandName.isHidden = narrow
    leading.constant = narrow ? 0 : Self.sidebarWidth
    titleLeading.constant = narrow ? 84 : 15
    brandWidth.constant = narrow ? 0 : wordmarkWidth
  }

  enum EmptyState {
    case noMatch, missing(PersonalFolder), scope, snapshot, rescan
  }

  func showEmpty(_ state: EmptyState?) {
    empty.isHidden = state == nil
    switch state {
    case .noMatch:
      emptyTitle.stringValue = "没有匹配的文件"
      emptyDetail.stringValue = "试试更短的关键词，或放宽筛选条件。"
      emptyAction.title = "查看全部文件"
    case .missing(let folder):
      emptyTitle.stringValue = "\(folder.title)未加入索引"
      emptyDetail.stringValue = "允许读取\(folder.title)后，将自动重新搜索。"
      emptyAction.title = "搜索范围…"
    case .scope:
      emptyTitle.stringValue = "索引中还没有文件"
      emptyDetail.stringValue = "可在搜索范围中选择要加入的文件夹。"
      emptyAction.title = "搜索范围…"
    case .snapshot:
      emptyTitle.stringValue = "这份索引或清单中没有文件"
      emptyDetail.stringValue = "可以打开另一份索引或 EFU 清单。"
      emptyAction.title = "打开索引或清单…"
    case .rescan:
      emptyTitle.stringValue = "索引需要更新"
      emptyDetail.stringValue = "可重新扫描当前范围来更新索引。"
      emptyAction.title = "重新扫描"
    case .none: break
    }
  }
}

/// The native source list handles arrow keys, row selection, scrolling and VoiceOver.
final class ClassicSidebar: NSVisualEffectView, NSTableViewDataSource, NSTableViewDelegate {
  private static let rows: [FileCollection?] = [nil, .all, .recent, nil, .folders, .documents, .images,
    .audio, .media, .archives, .code, .apps]
  let list = NSTableView()
  var choose: ((FileCollection) -> Void)?
  private var syncing = false

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .sidebar
    blendingMode = .behindWindow
    let column = NSTableColumn(identifier: .init("Category"))
    column.resizingMask = .autoresizingMask
    list.addTableColumn(column)
    list.headerView = nil
    list.style = .sourceList
    list.backgroundColor = .clear
    list.allowsEmptySelection = false
    list.floatsGroupRows = false
    list.dataSource = self
    list.delegate = self
    list.setAccessibilityLabel("搜索分类")
    let scroll = NSScrollView()
    scroll.documentView = list
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scroll)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: topAnchor, constant: 78),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
    ])
  }
  required init?(coder: NSCoder) { nil }

  func select(_ item: FileCollection) {
    guard let index = Self.rows.firstIndex(of: item), index != list.selectedRow else { return }
    syncing = true
    list.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    list.scrollRowToVisible(index)
    syncing = false
  }
  func numberOfRows(in tableView: NSTableView) -> Int { Self.rows.count }
  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    Self.rows[row] == nil ? 27 : 32
  }
  func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { Self.rows[row] == nil }
  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { Self.rows[row] != nil }
  func tableViewSelectionDidChange(_ notification: Notification) {
    let index = list.selectedRow
    guard !syncing, Self.rows.indices.contains(index), let item = Self.rows[index] else { return }
    choose?(item)
  }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let item = Self.rows[row]
    let label = NSTextField(labelWithString: item?.title ?? (row == 0 ? "资料库" : "文件类型"))
    label.font = BrandType.native(item == nil ? 12 : 14, item == nil ? .medium : .regular)
    label.textColor = item == nil ? .secondaryLabelColor : .labelColor
    let cell = NSTableCellView()
    cell.textField = label
    label.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(label)
    if let item {
      let image = NSImageView()
      image.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
      image.symbolConfiguration = .init(pointSize: 15, weight: .medium)
      image.contentTintColor = .controlAccentColor
      image.setAccessibilityElement(false)
      image.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(image)
      cell.imageView = image
      NSLayoutConstraint.activate([
        image.widthAnchor.constraint(equalToConstant: 20),
        image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
      ])
    }
    label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: item == nil ? 5 : 35).isActive = true
    label.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
    return cell
  }
}

/// Keep the native button's tracking, keyboard and accessibility behavior.
final class ClassicSearchButton: NSButton {
  init(symbol: String, label: String) {
    super.init(frame: .zero)
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
    isBordered = false
    imagePosition = .imageOnly
    toolTip = label
    setAccessibilityLabel(label)
    widthAnchor.constraint(equalToConstant: 38).isActive = true
    heightAnchor.constraint(equalToConstant: 38).isActive = true
  }
  required init?(coder: NSCoder) { nil }
  override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
  override func draw(_ dirtyRect: NSRect) {
    let side = min(bounds.width, bounds.height) - 1
    let path = NSBezierPath(ovalIn: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2,
      width: side, height: side))
    let active = state == .on
    (active ? NSColor.selectedContentBackgroundColor : NSColor.textBackgroundColor).setFill()
    path.fill()
    if isHighlighted { NSColor.labelColor.withAlphaComponent(0.12).setFill(); path.fill() }
    (NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? NSColor.labelColor : .separatorColor).setStroke()
    path.stroke()
    super.draw(dirtyRect)
  }
}
