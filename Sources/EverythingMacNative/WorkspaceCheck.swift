import AppKit
import ScreenCaptureKit
import SwiftUI

/// Exercises the live window on an isolated fixture. Only this application's window is captured.
@MainActor
@available(macOS 14, *)
enum WorkspaceCheck {
  static func run(_ model: Model, _ window: NSWindow, _ output: URL) {
    Task {
      var checked: [String] = []
      do {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try await wait { model.ready && !model.searching && model.total > 0 }
        let total = model.total
        @MainActor func descendant<T: NSView>(_ type: T.Type, _ view: NSView?) -> T? {
          if let found = view as? T { return found }
          for child in view?.subviews ?? [] {
            if let found = descendant(type, child) { return found }
          }
          return nil
        }
        @MainActor func click(at point: NSPoint) throws {
          for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let click = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
              context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
              throw messageError("无法生成窗口点击")
            }
            window.sendEvent(click)
          }
        }
        if CommandLine.arguments.contains("--events-only") {
          model.activeTab = "events"
          let event = try JSONDecoder().decode(FileEvent.self, from: Data(
            #"{"id":0,"path":"/tmp/event.txt","flags":"EventFlag(ItemModified | ItemIsFile)","time":1800000000}"#.utf8
          ))
          model.updateEvents([event, event], processed: 2)
          try await wait { descendant(NSTableView.self, window.contentView)?.numberOfRows == 2 }
          guard let eventTable = descendant(NSTableView.self, window.contentView),
            !eventTable.usesAlternatingRowBackgroundColors
          else { throw messageError("索引动态的表格底色未与结果表对齐") }
          let row = eventTable.rect(ofRow: 0)
          try click(at: eventTable.convert(NSPoint(x: row.midX, y: row.midY), to: nil))
          try await wait { eventTable.selectedRowIndexes == IndexSet(integer: 0) }
          model.updateEvents([event, event, event], processed: 3)
          try await wait { eventTable.selectedRowIndexes == IndexSet(integer: 1) }
          try await capture(window, output, "events-selection")
          checked.append("Identical filesystem events select one row and retain selection after a live prepend")
          try JSONEncoder().encode(checked).write(to: output.appendingPathComponent("ui-check.json"))
          requestTermination()
          return
        }
        guard let table = descendant(ResultsView.self, window.contentView),
          let field = descendant(QueryTextField.self, window.contentView)
        else { throw messageError("Missing native results table or search field") }
        guard model.activeQueryEditor != nil else {
          throw messageError("The search field must receive keyboard focus on launch")
        }
        let keystrokes: [(String, UInt16, String)] = [("a", 0, "a"), ("\u{7f}", 51, "")]
        for (characters, keyCode, expected) in keystrokes {
          guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode) else { throw messageError("Unable to create a search keystroke") }
          window.sendEvent(key)
          guard model.query == expected else { throw messageError("Search did not receive the startup keystroke") }
        }
        try await wait { !model.searching && model.total == total }
        checked.append("The launch window accepts search keystrokes without a click")
        // A previous session can restore a compact window. Start the wide inspector
        // checks at the standard size before exercising the popover separately.
        window.setContentSize(.init(width: 1140, height: 720))
        if #available(macOS 26, *) {
          let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
          let background: NSColor = solid ? .controlBackgroundColor : .clear
          guard table.backgroundColor == background, table.enclosingScrollView?.drawsBackground == solid
          else { throw messageError("结果表的背景与当前透明度设置不符") }
          checked.append("The native table uses the window material or the system solid background")
        }
        guard
          field.font?.fontName == BrandType.native(17).fontName,
          let item = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView,
          item.textField?.font?.fontName == BrandType.native(14).fontName,
          BrandMark.artwork != nil
        else { throw messageError("字体或应用标志未实际加载") }
        let bundledFaces =
          Bundle.main.url(
            forResource: "Smartisan_Compact-Regular", withExtension: "ttf", subdirectory: "Fonts")
          != nil
        if bundledFaces && BrandType.availableFaces.count != BrandFace.allCases.count {
          throw messageError("随包字体未全部注册")
        }
        checked.append(
          bundledFaces
            ? "All three bundled Smartisan faces and native controls verified"
            : "Public build uses installed faces or native fallback; field, row and icon verified")
        guard let inputView = field.superview as? QueryInputView else {
          throw messageError("搜索编辑器缺失")
        }
        if #unavailable(macOS 27) {
          if #available(macOS 26, *) {
            let ancestors = sequence(first: inputView as NSView, next: \.superview)
            guard ancestors.contains(where: { ($0 as? NSGlassEffectView)?.contentView === inputView }) else {
              throw messageError("macOS 26 搜索编辑器未加载原生玻璃容器")
            }
            checked.append("macOS 26 places the native search editor inside the AppKit glass view")
          }
        }
        try await wait {
          guard let name = table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? ResultCell,
            !name.awaitingIcon, let icon = name.imageView?.image else { return false }
          let edges = icon.representations.compactMap { ($0 as? NSBitmapImageRep)?.pixelsWide }
          return edges.contains(19) && edges.contains(38)
        }
        checked.append("File-specific Finder artwork arrives as native 1× and 2× bitmap representations")
        var geometries: [[String: Any]] = []
        var inkFailures: [String] = []
        @MainActor func checkInput(_ state: String, image: String? = nil) throws {
          window.contentView?.layoutSubtreeIfNeeded()
          let icon = inputView.icon.frame
          let text = field.frame
          let clear = inputView.clear.frame
          let gap = text.minX - icon.maxX
          let dy = abs(clear.midY - icon.midY)
          guard gap >= 8, clear.minX - text.maxX >= 5, dy <= 1, text.width > 40,
            text.minY >= inputView.bounds.minY, text.maxY <= inputView.bounds.maxY
          else {
            throw messageError(
              "搜索框几何异常 \(state) icon=\(icon) editor=\(text) clear=\(clear) outer=\(inputView.bounds)"
            )
          }
          var ink: SearchInkCheck.Sample?
          if let image {
            let file = output.appendingPathComponent(image + ".png")
            ink = try SearchInkCheck.measure(inputView, window: window, png: file)
            if let ink, ink.contrast < 4.5 || abs(ink.offset) > 1 {
              inkFailures.append("\(state) top=\(ink.top) bottom=\(ink.bottom) contrast=\(ink.contrast)")
            }
          }
          geometries.append([
            "textContrast": ink?.contrast as Any, "inkOffsetPt": ink?.offset as Any,
            "inkTopPt": ink?.top as Any, "inkBottomPt": ink?.bottom as Any,
            "state": state, "font": field.font?.fontName ?? "", "displayScale": window.backingScaleFactor,
            "leadingGapPt": gap,
            "trailingGapPt": clear.minX - text.maxX,
            "accessoryCenterDeltaPt": dy, "editorWidthPt": text.width,
            "clearVisible": !inputView.clear.isHidden,
          ])
        }
        let input = { (text: String) in
          window.makeFirstResponder(field)
          field.stringValue = text
          field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        @MainActor func checkOpaqueWorkspace(_ name: String) async throws {
          guard #available(macOS 26, *) else { return }
          let selection = table.selectedRowIndexes
          let editor = field.currentEditor()
          let background = table.backgroundColor
          let query = model.query
          for opaque in [true, false] {
            try model.prefs.update { $0.opaqueWorkspace = opaque }
            try await capture(window, output, name + (opaque ? "-opaque" : "-restored"))
            guard field.window === window, table.window === window, editor != nil,
              field.currentEditor() === editor, model.query == query,
              table.selectedRowIndexes == selection, table.backgroundColor == background
            else { throw messageError("切换主窗口背景后编辑器、搜索条件或表格状态发生变化") }
          }
          checked.append("Workspace background round trip keeps editor, query and table state in \(name) mode")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        try await capture(window, output, "light")
        try checkInput("light-empty", image: "light")
        try await checkOpaqueWorkspace("light")
        let emptyGeneration = model.displayedGeneration
        let emptyEditor = field.currentEditor()
        for enabled in [true, false] {
          model.fuzzySearch = enabled
          model.changed()
          guard model.generation == emptyGeneration, !model.searching, table.numberOfRows == total,
            emptyEditor === field.currentEditor() else {
            throw messageError("切换空查询不应重排列表或重建编辑器")
          }
        }
        checked.append("An empty fuzzy toggle preserves the result generation, rows and editor")
        guard field.accessibilityPlaceholderValue() == inputView.prompt.stringValue,
          !inputView.prompt.isAccessibilityElement(), !inputView.prompt.isHidden
        else { throw messageError("搜索提示的辅助功能异常") }
        guard inputView.acceptsFirstMouse(for: nil), field.acceptsFirstMouse(for: nil) else {
          throw messageError("搜索框未接受非活动窗口的首次点击")
        }
        // Exercise the capsule's leading inset from the normal window event dispatcher.
        window.makeFirstResponder(table)
        try click(at: inputView.convert(NSPoint(x: 7, y: inputView.bounds.midY), to: nil))
        do { try await wait { model.activeQueryEditor != nil } }
        catch {
          throw messageError("点击搜索框后编辑器未就绪 active=\(NSApp.isActive) key=\(window.isKeyWindow) responder=\(String(describing: window.firstResponder.map { type(of: $0) }))")
        }
        checked.append("Both the input surface and its native editor accept the activating mouse click")
        checked.append("Capsule edge focuses the native editor, with one accessible search prompt")
        try await checkEmptyComposition(inputView, model: model, window: window, output: output)
        checked.append("First marked character hides the prompt; cancellation, candidate commit and clearing restore the correct state")
        input("ext:swift")
        try await wait { model.query == "ext:swift" && !model.searching && model.total == 2 }
        checked.append("AppKit query field → two indexed Swift files")
        try await wait { table.numberOfRows == 2 && model.rows[1] != nil }
        table.layoutSubtreeIfNeeded()
        let both = IndexSet(integersIn: 0..<2)
        let point = table.convert(NSPoint(x: table.bounds.midX, y: table.rect(ofRow: 1).midY), to: nil)
        guard let contextClick = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
          let menu = table.menu(for: contextClick),
          table.selectedRowIndexes == IndexSet(integer: 1),
          menu.items.contains(where: { $0.representedObject as? String == "copy" }) else {
          throw messageError("右键未定位到所点结果")
        }
        table.selectRowIndexes(both, byExtendingSelection: false)
        try await wait { model.selectionCount == 2 && !model.selectionLoading }
        guard table.menu(for: contextClick) != nil, table.selectedRowIndexes == both,
          table.canDragRows(with: both, at: table.convert(point, from: nil)),
          both.allSatisfy({ index in
            let item = table.dataSource?.tableView?(table, pasteboardWriterForRow: index) as? NSURL
            return item?.isFileURL == true && item?.path == model.rows[index]?.path
          }),
          let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? ResultCell,
          let label = cell.textField,
          abs(label.frame.midY - cell.bounds.midY) <= 0.5 else {
          throw messageError("多选菜单、文件拖出或行内文字位置异常")
        }
        try await capture(window, output, "results-selected")
        checked.append("Right click targets a row, preserves a group and exports both native file URLs with centered labels")
        table.deselectAll(nil)
        input("海岸")
        try await wait { model.total == 1 && model.rows[0]?.path.contains("海岸") == true }
        if let editor = field.currentEditor() as? NSTextView {
          editor.setSelectedRange(NSRange(location: 0, length: 0))
        }
        try await capture(window, output, "focused")
        try checkInput("focused-Chinese", image: "focused")
        guard inputView.prompt.isHidden else { throw messageError("输入时提示应退出绘制") }
        window.makeFirstResponder(table)
        try await capture(window, output, "inactive")
        try checkInput("unfocused-Chinese", image: "inactive")
        checked.append("Unicode name query, unchanged baseline after focus leaves")
        inputView.clear.performClick(nil)
        try await wait { model.query.isEmpty && model.total == total && !model.searching }
        guard field.currentEditor() != nil, inputView.clear.isHidden else {
          throw messageError("清除后输入焦点异常")
        }
        checked.append("Real clear button empties the query, retains focus and restores results")
        if #available(macOS 26, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
          try await checkFolderFilterSurface(inputView, model: model, window: window, output: output)
          checked.append("The folder and match filters render as separate circular controls in every file category")
        }
        model.collection = .documents
        try await wait { model.total > 0 && model.total < total && !model.searching }
        checked.append("Sidebar category narrows the complete result set")
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try await wait { model.selectionCount == 1 && !model.selectedPaths.isEmpty }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        guard let content = window.contentView else { throw messageError("主窗口内容缺失") }
        let trailingEdge = content.convert(content.bounds, to: nil).maxX
        @MainActor func inspectorReveal() -> CGFloat {
          guard let anchor = descendant(InspectorAnchor.self, content) else { return 0 }
          return trailingEdge - anchor.convert(NSPoint.zero, to: nil).x
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var sawSlide = false
        model.inspectOpen = true
        try await wait {
          let revealed = inspectorReveal()
          sawSlide = sawSlide || (8..<205).contains(revealed)
          return revealed >= 220
        }
        guard sawSlide != reduceMotion else {
          throw messageError(reduceMotion ? "减少动态效果时右栏仍然滑动" : "右栏未从右缘滑入")
        }
        checked.append(
          reduceMotion ? "Inspector opens immediately with Reduce Motion" : "Inspector slides in from the trailing edge")
        model.focusSearch()
        try await wait { model.activeQueryEditor != nil }
        try await capture(window, output, "dark")
        try checkInput("dark-inspector-focused", image: "dark")
        try await checkOpaqueWorkspace("dark")
        window.makeFirstResponder(table)
        try await wait { model.activeQueryEditor == nil }
        try await capture(window, output, "dark-idle")
        try checkInput("dark-inspector-idle", image: "dark-idle")
        checked.append("Single selection, inspector, dark appearance")
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        input("文件 Agpy 2026")
        try await wait { model.query == "文件 Agpy 2026" && !model.searching }
        model.activeQueryEditor?.setSelectedRange(NSRange(location: 0, length: 0))
        try await capture(window, output, "high-contrast")
        try checkInput("high-contrast-mixed", image: "high-contrast")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        model.inspectOpen = false
        try await wait { inspectorReveal() < 205 }
        model.inspectOpen = true
        try await wait { inspectorReveal() >= 220 }
        model.inspectOpen = false
        try await wait { descendant(InspectorAnchor.self, window.contentView) == nil }
        checked.append("Inline inspector reopens mid-transition and clears when closed")
        model.collection = .all
        input("unlikely-to-exist-fixture-48613")
        try await wait { model.total == 0 && !model.searching }
        window.setContentSize(.init(width: 790, height: 515))
        try await capture(window, output, "compact")
        try checkInput("compact-long-query", image: "compact")
        checked.append(
          "Separated input lanes and centered controls in light, dark, active and compact windows")
        checked.append("Compact window, empty results, no horizontal window growth")
        let editor = field.currentEditor()
        let originalFrame = inputView.convert(inputView.bounds, to: nil)
        input("海记")
        try await wait { model.successfulSearchState?.query == "海记" && model.total == 0 }
        model.fuzzySearch = true
        try await wait { !model.searching && model.total == 1 && model.rows[0]?.path.hasSuffix("海岸田野笔记.md") == true }
        try await capture(window, output, "fuzzy")
        guard model.fuzzyHighlights.terms == ["海记"], field.currentEditor() === editor,
          inputView.convert(inputView.bounds, to: nil) == originalFrame,
          let last = table.tableColumns.lastIndex(where: { !$0.isHidden }),
          table.rect(ofColumn: last).maxX <= table.visibleRect.maxX + 1
        else { throw messageError("切换匹配模式时编辑器、搜索框位置或紧凑列宽异常") }
        model.fuzzySearch = false
        try await wait { model.total == 0 && !model.searching && model.fuzzyHighlights.terms.isEmpty }
        checked.append("Fuzzy matching toggles in place, keeps the editor and fits all four compact columns")
        try await checkIndexingResults(model, window: window, table: table, input: input)
        checked.append("Index updates keep real hits visible and defer a definitive empty state until the current query finishes")
        model.inspectOpen = true
        try await wait {
          NSApp.windows.contains { other in
            other !== window && other.isVisible
              && (descendant(InspectorAnchor.self, other.contentView)?.visibleRect.width ?? 0) > 205
          }
        }
        model.inspectOpen = false
        checked.append(
          "Narrow inspector opens in its own native popover without shrinking the result table")
        let paths = [
          (#"D:\资料\合同.pdf"#, true, "合同.pdf", #"D:\资料"#),
          (#"\\server\share\合同.pdf"#, true, "合同.pdf", #"\\server\share"#),
          (#"D:\合同.pdf"#, true, "合同.pdf", #"D:\"#),
          (#"/tmp/a\b.txt"#, false, #"a\b.txt"#, "/tmp"),
          ("/", false, "/", "/"),
        ]
        for (path, offline, name, parent) in paths {
          guard DisplayPath.name(path, offline: offline) == name,
            DisplayPath.parent(path, offline: offline) == parent
          else { throw messageError("离线路径或本机路径的文件名和父目录不匹配") }
        }
        checked.append("Native and offline Windows names retain their path spelling")
        model.activeTab = "events"
        model.eventFilter = "未匹配的路径"
        try await wait { field.accessibilityLabel() == "筛选动态" }
        inputView.clear.performClick(nil)
        try await wait { model.eventFilter.isEmpty }
        try await wait { !inputView.prompt.isHidden && inputView.prompt.stringValue.contains("索引动态") }
        try await capture(window, output, "events")
        try checkInput("events-placeholder", image: "events")
        checked.append("Events prompt and mixed Chinese/Latin glyphs in high contrast remain centred")
        checked.append("Events editor, clear button and empty event state")
        model.activeTab = "files"
        try await wait { field.accessibilityLabel() == "搜索" }
        input("")
        try await wait { model.total == total }
        window.setContentSize(.init(width: 1140, height: 720))
        NSApp.appearance = NSAppearance(named: .aqua)
        model.advancedOpen = true
        try await wait { window.attachedSheet != nil }
        try await capture(window, output, "advanced")
        guard let sheet = window.attachedSheet else { throw messageError("高级搜索面板提前关闭") }
        try await capture(sheet, output, "advanced-light", settleMS: 100)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await capture(sheet, output, "advanced-dark", settleMS: 260)
        if #available(macOS 26, *) {
          try checkFolderRow(in: sheet, field: "所在文件夹", action: "选择文件夹")
        }
        guard let picker = popup("重复项", in: sheet.contentView),
          let row = frame(.popUpButton, "重复项", in: sheet),
          let reference = frame(.textField, "文件内容", in: sheet),
          abs(row.minX - reference.minX) <= 1, abs(row.maxX - reference.maxX) <= 1,
          abs(row.height - reference.height) <= 1,
          picker.itemTitles == ["全部", "相同名称", "相同大小", "相同内容（SHA-256）"],
          picker.indexOfSelectedItem == 0
        else { throw messageError("重复项的名称、默认值或边界与表单不符") }
        try select(picker, index: 3)
        try await capture(sheet, output, "advanced-content", settleMS: 200)
        guard picker.indexOfSelectedItem == 3, frame(.popUpButton, "重复项", in: sheet) == row
        else { throw messageError("切换最长选项后重复项选择器移动") }
        checked.append("Folder action and duplicate picker align with the form, including the longest option")
        NSApp.appearance = NSAppearance(named: .aqua)
        model.advancedOpen = false
        checked.append("Advanced search sheet")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
          "everything-operations-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = folder.appendingPathComponent("old01.md")
        let two = folder.appendingPathComponent("old02.md")
        let conflict = folder.appendingPathComponent("new02.md")
        try Data("first".utf8).write(to: one)
        try Data("second".utf8).write(to: two)
        try Data("preserve".utf8).write(to: conflict)
        let plan = try FileBatch.plan(
          [one.path, two.path], find: "^old(.*)$", replacement: "new$1", regex: true)
        guard (try? FileBatch.apply(plan)) == nil, FileManager.default.fileExists(atPath: one.path),
          try Data(contentsOf: conflict) == Data("preserve".utf8)
        else { throw messageError("重名时回退失败") }
        try FileManager.default.removeItem(at: conflict)
        try FileBatch.apply(plan)
        let copy = folder.appendingPathComponent("copies")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileBatch.transfer([conflict.path], to: copy, move: false)
        try FileBatch.transfer([plan[0].destination.path], to: copy, move: true)
        guard try Data(contentsOf: copy.appendingPathComponent("new01.md")) == Data("first".utf8),
          try Data(contentsOf: copy.appendingPathComponent("new02.md")) == Data("second".utf8)
        else {
          throw messageError("移动或拷贝后内容不一致")
        }
        checked.append("Batch rename capture groups, collision rollback, copy and move")
        try model.library.save(
          name: "Swift 源码", state: SearchState(query: "ext:swift", directory: "", sensitive: false),
          alias: "codefiles")
        input("codefiles:")
        try await wait { model.total == 2 && !model.searching }
        guard try model.library.expandedQuery(#""codefiles:""#) == #""codefiles:""# else {
          throw messageError("引号内宏被替换")
        }
        let swiftPath = model.rows[0]?.path ?? ""
        guard !swiftPath.isEmpty else { throw messageError("缺少隐藏测试样本") }
        model.library.omit([swiftPath])
        model.submit()
        try await wait { model.total == 1 && !model.searching }
        model.library.unomit(nil)
        model.submit()
        try await wait { model.total == 2 && !model.searching }
        checked.append("Bookmark macro, quoting, omitted results and restore")
        model.newQueryTab()
        input("海岸")
        try await wait { model.total == 1 && !model.searching }
        model.rememberQuery()
        model.selectQueryTab(0)
        try await wait { model.query == "codefiles:" && model.total == 2 }
        model.closeQueryTab(0)
        try await wait { model.query == "海岸" && model.total == 1 }
        model.travel(backward: true)
        try await wait { model.query.isEmpty && model.total == total }
        model.travel(backward: false)
        try await wait { model.query == "海岸" && model.total == 1 }
        checked.append("Independent query tabs, close, back and forward")
        for query in ["pic:", "ext:swift", "report"] {
          model.newQueryTab()
          input(query)
        }
        try await wait { !model.searching && frame(.button, "关闭「report」", in: window) != nil }
        window.setContentSize(.init(width: 760, height: 560))
        try await capture(window, output, "tabs-compact")
        guard let close = frame(.button, "关闭「report」", in: window),
          let plus = frame(.button, "新建搜索标签页", in: window),
          window.frame.contains(close), close.maxX <= plus.minX, close.width >= 24, close.height >= 24
        else { throw messageError("收窄窗口后末个标签页的关闭按钮被遮挡") }
        try click(at: window.convertPoint(fromScreen: CGPoint(x: close.midX, y: close.midY)))
        try await wait { model.tabs.count == 3 && model.query == "ext:swift" }
        checked.append("The active tab remains visible and closes independently after narrowing the window")
        let probe = SelectionLayerView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        window.contentView?.addSubview(probe)
        let start = CGRect(x: 0.25, y: 0.25, width: 90.5, height: 30)
        let end = start.offsetBy(dx: 0, dy: 35)
        probe.show(start, color: .systemOrange, reduceMotion: false)
        probe.show(end, color: .systemOrange, reduceMotion: false)
        guard let marker = probe.layer?.sublayers?.first, marker.animation(forKey: "selection") != nil
        else { throw messageError("侧栏选区没有启动转场") }
        probe.show(end, color: .systemOrange, reduceMotion: true)
        let aligned = probe.convertToLayer(probe.backingAlignedRect(end, options: .alignAllEdgesNearest))
        guard marker.frame == aligned, marker.animation(forKey: "selection") == nil else {
          throw messageError("减少动态效果时选区没有停在目标像素")
        }
        probe.removeFromSuperview()
        checked.append("Sidebar animation snaps to the backing pixel grid when Reduce Motion is enabled mid-flight")
        let metrics = try JSONSerialization.data(
          withJSONObject: geometries, options: [.prettyPrinted, .sortedKeys])
        try metrics.write(to: output.appendingPathComponent("field-geometry.json"))
        guard inkFailures.isEmpty else { throw messageError(inkFailures.joined(separator: "\n")) }
        let data = try JSONEncoder().encode(checked)
        try data.write(to: output.appendingPathComponent("ui-check.json"))
        requestTermination()
      } catch {
        try? String(describing: error).write(
          to: output.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
        requestTermination()
      }
    }
  }
  @available(macOS 26, *)
  private static func checkFolderFilterSurface(
    _ input: QueryInputView, model: Model, window: NSWindow, output: URL
  ) async throws {
    let appearance = NSApp.appearance
    defer {
      NSApp.appearance = appearance
      model.collection = .all
    }
    NSApp.appearance = NSAppearance(named: .darkAqua)
    for collection in FileCollection.allCases {
      model.collection = collection
      let name = "folder-filter-" + collection.rawValue
      try await capture(window, output, name)
      let png = output.appendingPathComponent(name + ".png")
      guard let image = NSBitmapImageRep(data: try Data(contentsOf: png)) else {
        throw messageError("缺少文件夹按钮窗口截图")
      }
      let field = input.convert(input.bounds, to: nil)
      let scale = CGFloat(image.pixelsWide) / window.frame.width
      // Sample above the symbols across the gap, the folder circle, the second gap, and the match circle.
      let y = image.pixelsHigh - Int(((field.midY + 10) * scale).rounded())
      func brightness(at offset: CGFloat) -> CGFloat? {
        let x = Int(((field.maxX + offset) * scale).rounded())
        guard let rgb = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        return (rgb.redComponent + rgb.greenComponent + rgb.blueComponent) / 3
      }
      guard let leadingGap = brightness(at: 5), let folder = brightness(at: 27),
        let middleGap = brightness(at: 54), let match = brightness(at: 74),
        min(folder, match) - max(leadingGap, middleGap) >= 0.025
      else { throw messageError("搜索框旁的两个筛选按钮未保持独立的圆形轮廓 \(collection.title)") }
    }
  }
  private static func checkEmptyComposition(
    _ host: QueryInputView, model: Model, window: NSWindow, output: URL
  ) async throws {
    guard let editor = model.activeQueryEditor, editor.string.isEmpty, !host.prompt.isHidden else {
      throw messageError("组字测试需要已聚焦的空搜索框")
    }
    let originalResultCount = model.total
    let insertion = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("w", selectedRange: NSRange(location: 1, length: 0), replacementRange: insertion)
    let hiddenAtFirstKey = host.prompt.isHidden
    editor.setMarkedText("wo", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.markedRange())
    let originalAppearance = NSApp.appearance
    defer { NSApp.appearance = originalAppearance }
    let scenes: [(NSAppearance.Name, String)] = [(.aqua, "pinyin-marked"), (.darkAqua, "pinyin-marked-dark")]
    for (appearance, name) in scenes {
      NSApp.appearance = NSAppearance(named: appearance)
      try await capture(window, output, name)
      guard hiddenAtFirstKey, host.prompt.isHidden, editor.hasMarkedText(), editor.string == "wo",
        model.query.isEmpty, model.total == originalResultCount, !model.searching
      else { throw messageError("拼音组字与空框提示重叠，或拼音提前进入了查询") }
      let ink = try SearchInkCheck.measure(
        host, window: window, png: output.appendingPathComponent(name + ".png"))
      let marked = editor.firstRect(forCharacterRange: editor.markedRange(), actualRange: nil)
      let field = window.convertToScreen(host.editor.convert(host.editor.bounds, to: nil))
      guard marked.width > 0, field.minX + ink.trailingEdge <= marked.maxX + 3 else {
        throw messageError("组字截图中拼音末尾仍有多余笔画：\(name)")
      }
    }

    editor.insertText("", replacementRange: editor.markedRange())
    guard !editor.hasMarkedText(), editor.string.isEmpty, !host.prompt.isHidden,
      host.clear.isHidden, model.query.isEmpty else { throw messageError("取消组字后空框提示未恢复") }
    editor.setMarkedText("w", selectedRange: NSRange(location: 1, length: 0), replacementRange: insertion)
    host.clear.performClick(nil)
    guard !editor.hasMarkedText(), editor.string.isEmpty, !host.prompt.isHidden,
      model.query.isEmpty else { throw messageError("清除按钮未结束正在进行的组字") }
    editor.setMarkedText("wo", selectedRange: NSRange(location: 2, length: 0), replacementRange: insertion)
    editor.insertText("我", replacementRange: editor.markedRange())
    try await wait { model.query == "我" && !model.searching }
    guard !editor.hasMarkedText(), host.prompt.isHidden else { throw messageError("选字上屏后提示重新出现") }
    host.clear.performClick(nil)
    try await wait {
      model.query.isEmpty && model.total == originalResultCount && !model.searching && !host.prompt.isHidden
    }
  }

  private static func checkIndexingResults(
    _ model: Model, window: NSWindow, table: ResultsView, input: (String) -> Void
  ) async throws {
    func contains(_ identifier: String, in value: Any) -> Bool {
      let element = value as AnyObject
      if element.accessibilityIdentifier?() == identifier { return true }
      return (element.accessibilityChildren?() ?? []).contains { contains(identifier, in: $0) }
    }
    func showsEmpty(_ empty: Bool, count: Bool) -> Bool {
      contains("search-empty", in: window) == empty && contains("search-result-count", in: window) == count
    }
    try await wait { showsEmpty(true, count: true) }
    model.scanning = true
    try await wait { showsEmpty(false, count: false) }
    model.scanning = false
    try await wait { showsEmpty(true, count: true) }

    model.scopeUpdating = true
    try await wait { showsEmpty(false, count: false) }
    input("ext:swift")
    try await wait { model.total == 2 && table.numberOfRows == 2 && showsEmpty(false, count: true) }
    input("missing-while-indexing-48613")
    try await wait { model.total == 0 && !model.searching && showsEmpty(false, count: false) }

    // The last folder can finish while a newer edit is still in its debounce.
    // Hold the subsequent query as well, then verify the final empty result.
    do {
      let gate = DispatchSemaphore(value: 0)
      let delay = model.prefs.debounce
      defer { model.prefs.debounce = delay; gate.signal() }
      model.prefs.debounce = 300
      model.engine.queue.async { _ = gate.wait(timeout: .now() + 5) }
      input("unlikely-to-exist-fixture-48613")
      model.scopeUpdating = false
      guard model.debounceWork != nil, !model.emptyResultIsFinal else {
        throw messageError("索引补建结束时显示了上一代查询的零结果")
      }
      try await wait { model.searching && showsEmpty(false, count: false) }
    }
    try await wait { !model.searching && showsEmpty(true, count: true) }
  }

  static func frame(_ role: NSAccessibility.Role, _ label: String, in value: Any) -> CGRect? {
    let element = value as AnyObject
    if element.accessibilityRole?() == role, element.accessibilityLabel?() == label {
      return element.accessibilityFrame?()
    }
    for child in element.accessibilityChildren?() ?? [] {
      if let found = frame(role, label, in: child) { return found }
    }
    return nil
  }

  static func checkFolderRow(in window: NSWindow, field: String, action: String) throws {
    guard let input = frame(.textField, field, in: window), let button = frame(.button, action, in: window),
      abs(input.midY - button.midY) <= 1, abs(input.height - button.height) <= 1,
      abs(button.width - button.height) <= 1, button.height >= 28,
      (7...9).contains(button.minX - input.maxX)
    else { throw messageError("\(field)输入框和选择按钮未等高对齐") }
  }

  static func popup(_ label: String, in view: NSView?) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    return view?.subviews.lazy.compactMap { popup(label, in: $0) }.first
  }

  static func select(_ popup: NSPopUpButton, index: Int) throws {
    guard !popup.isBordered, popup.isEnabled, popup.itemArray.indices.contains(index),
      let action = popup.action else { throw messageError("选择器不可用或仍有独立底板") }
    popup.selectItem(at: index)
    guard popup.sendAction(action, to: popup.target) else { throw messageError("选择器未发送动作") }
  }

  private static func requestTermination() {
    // AppKit may run a nested loop while the Swift engine closes. End the actor task first.
    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in NSApp.terminate(nil) }
  }
  static func wait(_ test: () -> Bool) async throws {
    for _ in 0..<250 {
      if test() { return }
      try await Task.sleep(for: .milliseconds(40))
    }
    throw messageError("UI condition timed out")
  }
  // Stage Manager can return a tilted thumbnail while the app changes stages.
  @available(macOS 14.4, *)
  private static func fullSizeFilter(for window: NSWindow) async throws -> SCContentFilter {
    for _ in 0..<20 {
      let content = try await SCShareableContent.currentProcess
      if let owned = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
        let filter = SCContentFilter(desktopIndependentWindow: owned)
        if filter.contentRect.width >= window.frame.width - 2,
          filter.contentRect.height >= window.frame.height - 2 { return filter }
      }
      try await Task.sleep(for: .milliseconds(150))
    }
    throw messageError("未取得完整窗口，请保持测试窗口位于当前台前调度组")
  }
  static func capture(_ window: NSWindow, _ folder: URL, _ name: String, settleMS: Int = 460) async throws {
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(settleMS))
    let output = folder.appendingPathComponent(name + ".png")
    guard #available(macOS 14.4, *) else {
      guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { throw messageError("找不到当前应用的可截图窗口") }
      view.cacheDisplay(in: view.bounds, to: bitmap)
      guard let png = bitmap.representation(using: .png, properties: [:]) else { throw messageError("PNG 编码失败") }
      try png.write(to: output)
      return
    }
    let filter = try await fullSizeFilter(for: window)
    let config = SCStreamConfiguration()
    config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
    config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
    config.includeChildWindows = name == "advanced"
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: config)
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else {
      throw messageError("PNG 编码失败")
    }
    try data.write(to: output)
  }
}
