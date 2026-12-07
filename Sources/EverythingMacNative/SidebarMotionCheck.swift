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
  @objc private func frame(_ link: CADisplayLink) {
    let now = CACurrentMediaTime()
    if let previous { intervals.append((now - previous) * 1000) }
    previous = now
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
      window.makeKeyAndOrderFront(nil)
      link.add(to: .main, forMode: .common)
      let route: [FileCollection] = [.documents, .images, .folders, .all, .recent, .all]
      var latencies: [Double] = []
      for i in 0..<36 {
        let item = route[i % route.count]
        guard let target = anchor(content, item.title) else { throw messageError("缺少侧栏点击目标") }
        if i == 6 {
          intervals.removeAll()
          previous = nil
        }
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
    } catch { result["error"] = error.localizedDescription }
    link.invalidate()
    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
      try? data.write(to: URL(fileURLWithPath: output), options: .atomic)
    }
    model.close { _ in NSApp.terminate(nil) }
  }
}
