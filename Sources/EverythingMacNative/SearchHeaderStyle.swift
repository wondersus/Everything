import SwiftUI

/// Apply glass to the editor itself. A sibling backdrop composites above AppKit text in a glass container.
@available(macOS 14, *)
struct SearchChrome: ViewModifier {
  let focused: Bool
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    content
      .background { Capsule().fill(solid ? Color(nsColor: .textBackgroundColor) : .clear) }
      .everythingSearchMaterial(opaque: solid)
      .overlay {
        ZStack {
          if solid || contrast == .increased {
            Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
          }
          Capsule().strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor),
            lineWidth: contrast == .increased ? 3 : 2)
            .opacity(focused ? 1 : 0)
            .animation(reduceMotion || contrast == .increased ? nil : .easeOut(duration: 0.10), value: focused)
        }.allowsHitTesting(false).accessibilityHidden(true)
      }
  }
}

@available(macOS 14, *)
struct ActiveCriteria: View {
  @Bindable var model: Model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 6) {
        if model.sensitive { chip("区分大小写") { model.sensitive = false } }
        ForEach([(1, "完整路径"), (2, "完整单词"), (4, "正则表达式"), (8, "忽略变音符号")], id: \.0) { bit, label in
          if model.matchFlags & UInt8(bit) != 0 { chip(label) { model.matchFlags &= ~UInt8(bit) } }
        }
        if !model.directory.isEmpty { chip(model.directory) { model.directory = "" } }
      }
    }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
  }
  private func chip(_ text: String, clear: @escaping () -> Void) -> some View {
    Button {
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14), clear)
    } label: {
      HStack(spacing: 6) {
        Text(text).lineLimit(1)
        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
      }
    }.font(BrandType.caption).everythingButtonStyle().buttonBorderShape(.capsule).controlSize(.small)
      .help("移除条件")
  }
}
