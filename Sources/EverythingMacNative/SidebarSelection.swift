import AppKit
import QuartzCore
import SwiftUI

struct SelectedRowBounds: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    if let next = nextValue() { value = next }
  }
}

struct SidebarSelection: NSViewRepresentable {
  let rect: CGRect?
  let color: NSColor
  let reduceMotion: Bool
  func makeNSView(context: Context) -> SelectionLayerView { SelectionLayerView() }
  func updateNSView(_ view: SelectionLayerView, context: Context) {
    view.show(rect, color: color, reduceMotion: reduceMotion)
  }
}

final class SelectionLayerView: NSView {
  private let marker = CALayer()
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    marker.cornerRadius = 9
    marker.cornerCurve = .continuous
    layer?.addSublayer(marker)
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ rect: CGRect?, color: NSColor, reduceMotion: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    marker.backgroundColor = color.cgColor
    guard let rect, rect.width > 0 else {
      marker.isHidden = true
      marker.removeAllAnimations()
      return
    }
    let destination = convertToLayer(rect)
    let previous = marker.frame
    let from = marker.presentation()?.position ?? marker.position
    let shouldMove =
      !marker.isHidden && previous.width == destination.width
      && previous.height == destination.height && previous.midY != destination.midY
    marker.isHidden = false
    if reduceMotion { marker.removeAllAnimations() }
    guard previous != destination else { return }
    marker.frame = destination
    marker.removeAnimation(forKey: "selection")
    guard shouldMove, !reduceMotion, window != nil else { return }
    let move = CABasicAnimation(keyPath: "position")
    move.fromValue = NSValue(point: from)
    move.toValue = NSValue(point: marker.position)
    move.duration = 0.135
    move.timingFunction = CAMediaTimingFunction(name: .easeOut)
    marker.add(move, forKey: "selection")
  }
}
