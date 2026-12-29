import AppKit
import QuartzCore
import SwiftUI

/// Only diagnostics install markers. Button clicks use the normal AppKit event queue.
@available(macOS 14, *)
struct SidebarProbeAnchor: NSViewRepresentable {
  let title: String
  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.identifier = .init("probe." + title)
    return view
  }
  func updateNSView(_ nsView: NSView, context: Context) {}
}

@available(macOS 14, *)
@MainActor final class SidebarMotionCheck: NSObject {
  nonisolated static let enabled = CommandLine.arguments.contains("--motion-check")
  private var previous: CFTimeInterval?
  private var intervals: [Double] = []
  private weak var nativeResultsScroll: NSScrollView?
  private weak var nativeSidebarRow: NSView?
  private var detailFrames: [CGRect] = []
  private var sidebarRowWidths: [CGFloat] = []
  @objc private func frame(_ link: CADisplayLink) {
    let now = CACurrentMediaTime()
    if let previous { intervals.append((now - previous) * 1000) }
    previous = now
    if let scroll = nativeResultsScroll {
      detailFrames.append(scroll.convert(scroll.bounds, to: nil))
      sidebarRowWidths.append(nativeSidebarRow?.bounds.width ?? 0)
    }
  }

  func run(_ model: Model, window: NSWindow, output: String) async {
    guard let content = window.contentView else { return }
    let link = content.displayLink(target: self, selector: #selector(frame(_:)))
    var result: [String: Any] = [:]
    do {
      for _ in 0..<1200 where !model.ready || model.searching {
        try await Task.sleep(for: .milliseconds(50))
      }
      guard model.ready, !model.searching else { throw messageError("索引未就绪") }
      let count = model.total
      func anchor(_ view: NSView, _ title: String) -> NSView? {
        if view.identifier?.rawValue == "probe." + title { return view }
        for child in view.subviews { if let found = anchor(child, title) { return found } }
        return nil
      }
      func click(_ title: String) throws -> CFTimeInterval {
        guard let target = anchor(content, title) else { throw messageError("缺少侧栏点击目标 " + title) }
        let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        let start = CACurrentMediaTime()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
          guard
            let click = NSEvent.mouseEvent(
              with: type, location: point, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
              context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
          else { throw messageError("点击失败") }
          NSApp.postEvent(click, atStart: false)
        }
        return start
      }
      func descendant<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        for child in view.subviews { if let found = descendant(type, in: child) { return found } }
        return nil
      }
      window.makeKeyAndOrderFront(nil)
      link.add(to: .main, forMode: .common)
      let route: [FileCollection] = [.documents, .images, .folders, .all, .recent, .all]
      var latencies: [Double] = []
      for i in 0..<36 {
        let item = route[i % route.count]
        if i == 6 {
          intervals.removeAll()
          previous = nil
        }
        let start = try click(item.title)
        for _ in 0..<100 where model.collection != item {
          try await Task.sleep(for: .milliseconds(3))
        }
        guard model.collection == item else { throw messageError("侧栏未选中 " + item.title) }
        if i >= 6 { latencies.append((CACurrentMediaTime() - start) * 1000) }
        try await Task.sleep(for: .milliseconds(170))
      }
      guard intervals.count > 50 else { throw messageError("显示回调样本不足") }
      result = [
        "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "",
        "items": count, "clicks": latencies.count, "displayCallbackIntervalsMS": intervals,
        "clickToSelectionMS": latencies,
        "maximumFramesPerSecond": window.screen?.maximumFramesPerSecond ?? 0,
      ]
      let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      guard let selection = descendant(SelectionLayerView.self, in: content) else { throw messageError("缺少侧栏高亮图层") }
      var intermediatePositions: [String: Int] = [:]
      for (title, tab) in [("索引动态", "events"), (FileCollection.all.title, "files")] {
        guard let start = selection.selectionSample?.modelFrame.midY else {
          throw messageError("切换前缺少侧栏高亮")
        }
        _ = try click(title)
        var positions = Set<CGFloat>()
        for _ in 0..<30 {
          try await Task.sleep(for: .milliseconds(8))
          if let sample = selection.selectionSample, sample.isMoving, let midY = sample.presentedFrame?.midY {
            positions.insert(midY)
          }
        }
        guard model.activeTab == tab, let end = selection.selectionSample, !end.isMoving,
          let target = anchor(content, title)
        else { throw messageError("侧栏高亮未落到 " + title) }
        let targetCenter = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: selection)
        let finish = end.modelFrame.midY
        guard abs(finish - selection.convertToLayer(targetCenter).y) <= 1, abs(start - finish) > 1 else {
          throw messageError("侧栏高亮落在了错误的位置 " + title)
        }
        let count = positions.count { $0 > min(start, finish) + 1 && $0 < max(start, finish) - 1 }
        guard reduceMotion ? positions.isEmpty : count > 0 else {
          throw messageError("侧栏高亮切换到 \(title) 时的位移动画不符预期")
        }
        intermediatePositions[title] = count
      }
      result["eventTransitionIntermediatePositions"] = intermediatePositions
      intervals.removeAll()
      previous = nil
      var checked = 0
      for i in 0..<8 {
        let visible = !i.isMultiple(of: 2)
        withAnimation(
          NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? nil : .easeInOut(duration: 0.18)
        ) {
          model.sidebarVisibility = visible ? .all : .detailOnly
        }
        try await Task.sleep(for: .milliseconds(350))
        let marker = anchor(content, FileCollection.all.title)
        let clipped =
          marker.map { $0.visibleRect.isEmpty || $0.isHiddenOrHasHiddenAncestor } ?? true
        guard clipped != visible else { throw messageError("侧栏未按预期展开或收起") }
        checked += 1
      }
      result["splitTransitions"] = checked
      result["splitDisplayCallbackIntervalsMS"] = intervals

      // Match the real toolbar path; the native split view owns its animation.
      let sidebarAction = #selector(NSSplitViewController.toggleSidebar(_:))
      func pressSidebarButton() -> Bool {
        guard let toggle = window.toolbar?.items.first(where: {
          $0.itemIdentifier == .toggleSidebar || $0.action == sidebarAction
            || $0.itemIdentifier.rawValue.hasSuffix(".toggleSidebar")
        }) else { return false }
        // A SwiftUI-hosted toolbar item has no AppKit action. Exercise the
        // actual hit target, resolving its new position after every transition.
        guard let view = toggle.view, view.window === window, !view.visibleRect.isEmpty else {
          return NSApp.sendAction(toggle.action ?? sidebarAction, to: toggle.target, from: toggle)
        }
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
          guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
          else { return false }
          NSApp.postEvent(event, atStart: false)
        }
        return true
      }
      nativeSidebarRow = anchor(content, FileCollection.all.title)
      nativeResultsScroll = descendant(ResultsView.self, in: content)?.enclosingScrollView
      intervals.removeAll()
      previous = nil
      var nativeWidths: [[CGFloat]] = []
      var nativePositions: [[CGFloat]] = []
      var nativeRowWidths: [[CGFloat]] = []
      for i in 0..<8 {
        let visible = !i.isMultiple(of: 2)
        detailFrames.removeAll(keepingCapacity: true)
        sidebarRowWidths.removeAll(keepingCapacity: true)
        guard pressSidebarButton() else {
          throw messageError("侧栏工具栏按钮未能切换")
        }
        try await Task.sleep(for: .milliseconds(500))
        let marker = anchor(content, FileCollection.all.title)
        let clipped = marker.map { $0.visibleRect.isEmpty || $0.isHiddenOrHasHiddenAncestor } ?? true
        guard clipped != visible else { throw messageError("工具栏未按预期展开或收起侧栏") }
        nativeSidebarRow = marker ?? nativeSidebarRow
        nativeWidths.append(detailFrames.map(\.width))
        nativePositions.append(detailFrames.map(\.minX))
        nativeRowWidths.append(sidebarRowWidths)
      }
      result["nativeSplitTransitions"] = nativeWidths.count
      result["nativeSplitDetailWidths"] = nativeWidths
      result["nativeSplitDetailOrigins"] = nativePositions
      result["nativeSplitSidebarRowWidths"] = nativeRowWidths
      result["nativeSplitDisplayCallbackIntervalsMS"] = intervals
    } catch { result["error"] = error.localizedDescription }
    link.invalidate()
    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
      try? data.write(to: URL(fileURLWithPath: output), options: .atomic)
    }
    model.close { _ in NSApp.terminate(nil) }
  }
}
