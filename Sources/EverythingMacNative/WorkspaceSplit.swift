import SwiftUI

enum WorkspaceSplitMetrics {
  static let sidebarWidth: CGFloat = 184
  static let inspectorContent: CGFloat = 224
  static let inlineMinimum: CGFloat = 735
}

@available(macOS 14, *)
struct WorkspaceSplit<Detail: View>: View {
  let model: Model
  @ViewBuilder var detail: (_ compactHeader: Bool, _ inspectorWidth: CGFloat) -> Detail
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var expanded: Bool { model.sidebarVisibility != .detailOnly }

  var body: some View {
    GeometryReader { window in
      SlidingColumns(
        progress: expanded ? 1 : 0,
        available: window.size.width, inspecting: model.inspectOpen, reduceMotion: reduceMotion,
        sidebar: WorkspaceSidebar(model: model)
          .background(.regularMaterial, ignoresSafeAreaEdges: [.top, .bottom])
          .overlay(alignment: .trailing) {
            Color(nsColor: .separatorColor).frame(width: 1)
              .ignoresSafeArea(edges: .vertical).allowsHitTesting(false).accessibilityHidden(true)
          }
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
    let width = WorkspaceSplitMetrics.sidebarWidth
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
