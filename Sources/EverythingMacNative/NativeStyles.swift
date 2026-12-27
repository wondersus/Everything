import SwiftUI

@available(macOS 14, *)
extension View {
  @ViewBuilder func everythingButtonStyle(prominent: Bool = false) -> some View {
    if #available(macOS 26, *) {
      if prominent { self.buttonStyle(.glassProminent) }
      else { self.buttonStyle(.glass) }
    } else {
      if prominent { self.buttonStyle(.borderedProminent) }
      else { self.buttonStyle(.bordered) }
    }
  }

  @ViewBuilder func everythingSearchMaterial(opaque: Bool) -> some View {
    if #available(macOS 27, *) {
      self.glassEffect(opaque ? .identity : .regular, in: .capsule)
    } else if #available(macOS 26, *) {
      self // The native search field owns the glass on Tahoe.
    } else if opaque {
      self
    } else {
      self.background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1).allowsHitTesting(false) }
    }
  }
}

@available(macOS 14, *)
struct WindowMaterial: ViewModifier {
  var workspace = false
  var opaque = false
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    if #available(macOS 26, *) {
      let solid = reduceTransparency || contrast == .increased || (workspace && opaque)
      let base = Color(nsColor: .windowBackgroundColor)
      let backing = scheme == .dark ? 0.60 : 0.54
      let material = solid
        ? AnyShapeStyle(base)
        : AnyShapeStyle(Material.regular)
      content
        .background {
          if !solid {
            base.opacity(workspace ? backing : 0.44).ignoresSafeArea()
          }
        }
        .containerBackground(material, for: .window)
    } else {
      content
    }
  }
}

@available(macOS 14, *)
struct SearchGlassGroup<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    if #available(macOS 27, *) {
      GlassEffectContainer(spacing: 6, content: content)
    } else {
      content()
    }
  }
}
