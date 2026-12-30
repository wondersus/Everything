import SwiftUI

enum WorkspaceSplitMetrics {
  static let inspectorContent: CGFloat = 224
  static let inlineMinimum: CGFloat = 735
}

@available(macOS 14, *)
struct WorkspaceSplit<Detail: View>: View {
  let model: Model
  @ViewBuilder var detail: (_ compactHeader: Bool, _ inspectorWidth: CGFloat) -> Detail
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @SceneStorage("workspace.sidebarWidth") private var width = 209.0
  @GestureState private var drag: CGFloat = 0

  private var expanded: Bool { model.sidebarVisibility != .detailOnly }
  private func clamped(_ value: CGFloat) -> CGFloat { min(255, max(184, value.rounded())) }

  var body: some View {
    GeometryReader { window in
      SlidingColumns(
        progress: expanded ? 1 : 0, width: clamped(width + drag),
        available: window.size.width, inspecting: model.inspectOpen, reduceMotion: reduceMotion,
        sidebar: WorkspaceSidebar(model: model)
          .background(.regularMaterial, ignoresSafeAreaEdges: [.top, .bottom])
          .overlay(alignment: .trailing) { divider }
          .allowsHitTesting(expanded)
          .accessibilityHidden(!expanded),
        detail: detail
      )
      .animation(reduceMotion ? nil : .timingCurve(0.37, 0.16, 0.42, 1, duration: 0.24), value: expanded)
    }
    .toolbar {
      ToolbarItem(id: "workspace.toggleSidebar", placement: .navigation) {
        Button {
          model.sidebarVisibility = expanded ? .detailOnly : .all
        } label: {
          Label("切换边栏", systemImage: "sidebar.leading")
        }
        .help(expanded ? "隐藏边栏" : "显示边栏")
        .accessibilityValue(expanded ? "已展开" : "已收起")
        .keyboardShortcut("s", modifiers: [.control, .command])
      }
    }
  }

  @ViewBuilder private var divider: some View {
    let handle = Color.clear
      .frame(width: 7)
      .overlay(alignment: .trailing) { Divider().ignoresSafeArea() }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .updating($drag) { value, offset, _ in offset = value.translation.width }
          .onEnded { width = clamped(width + $0.translation.width) }
      )
      .accessibilityElement()
      .accessibilityLabel("边栏宽度")
      .accessibilityValue("\(Int(clamped(width + drag))) 点")
      .accessibilityAdjustableAction { direction in
        width = clamped(width + (direction == .increment ? 8 : -8))
      }
    if #available(macOS 15, *) {
      handle.pointerStyle(.columnResize)
    } else {
      handle.onHover { ($0 ? NSCursor.resizeLeftRight : .arrow).set() }
    }
  }
}

extension EnvironmentValues {
  private struct SlidingTableWidth: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
  }

  var slidingTableWidth: CGFloat? {
    get { self[SlidingTableWidth.self] }
    set { self[SlidingTableWidth.self] = newValue }
  }
}

// Keep both panes mounted. Only their shared edge interpolates, so a reversal
// picks up the current position and the result list cannot snap at handoff.
@available(macOS 14, *)
private struct SlidingColumns<Sidebar: View, Detail: View>: View, Animatable {
  var progress: CGFloat
  let width: CGFloat
  let available: CGFloat
  let inspecting: Bool
  let reduceMotion: Bool
  let sidebar: Sidebar
  let detail: (Bool, CGFloat) -> Detail

  var animatableData: CGFloat {
    get { progress }
    set { if !reduceMotion { progress = min(1, max(0, newValue)) } }
  }

  var body: some View {
    // When the inspector must become a popover, make room for the
    // sidebar and slide the inspector out along the same trajectory.
    let compact = WorkspaceSplitMetrics.inlineMinimum
    let full = WorkspaceSplitMetrics.inspectorContent + 1
    let closed = available < compact ? 0 : full
    let open = available - width < compact ? 0 : full
    let inspector = closed + (open - closed) * progress
    let occupied = inspecting ? max(closed, width + open) : width
    let sliding = progress > 0 && progress < 1
    HStack(spacing: 0) {
      sidebar.frame(width: width).frame(width: width * progress, alignment: .trailing)
      // Size the header for the narrower endpoint so its button never swaps mid-slide.
      detail(open == 0, inspector)
        .environment(\.slidingTableWidth, sliding ? available - occupied : nil)
    }
    .transaction(value: progress) { $0.animation = nil }
  }
}
