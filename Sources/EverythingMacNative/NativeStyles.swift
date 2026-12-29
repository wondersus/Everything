import AppKit
import SwiftUI

@available(macOS 14, *)
extension View {
  @ViewBuilder func everythingButtonStyle(prominent: Bool = false, shape: ButtonBorderShape = .capsule) -> some View {
    let button = self.buttonBorderShape(shape)
    if #available(macOS 26, *) {
      if prominent { button.buttonStyle(.glassProminent) }
      else { button.buttonStyle(.glass) }
    } else {
      if prominent { button.buttonStyle(.borderedProminent) }
      else { button.buttonStyle(.bordered) }
    }
  }

  func everythingFieldStyle() -> some View {
    textFieldStyle(.plain).modifier(EditorSurface(multiline: false))
  }

  func everythingEditorStyle() -> some View {
    scrollContentBackground(.hidden).modifier(EditorSurface(multiline: true))
  }

  @ViewBuilder func everythingPickerStyle() -> some View {
    if #available(macOS 26, *) {
      pickerStyle(.menu).menuStyle(.button).buttonStyle(.glass).buttonBorderShape(.capsule)
    } else {
      pickerStyle(.menu).menuStyle(.borderedButton)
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

// Keep the same editor (and field editor) when focus, appearance or contrast changes.
@available(macOS 14, *)
private struct EditorSurface: ViewModifier {
  let multiline: Bool
  @FocusState private var focused: Bool
  @Environment(\.controlActiveState) private var active
  @Environment(\.controlSize) private var size
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: multiline ? 12 : 20, style: .continuous)
    let opaque = solid || contrast == .increased
    let showsFocus = focused && active == .key
    let edge = Color(nsColor: showsFocus ? .keyboardFocusIndicatorColor : .separatorColor)
    let field = content.focused($focused)
      .padding(.horizontal, multiline ? 6 : 11).padding(.vertical, multiline ? 6 : 3)
      .frame(minHeight: size == .small ? 26 : 30)
    Group {
      if #available(macOS 26, *) {
        field.background(opaque ? Color(nsColor: .textBackgroundColor) : .clear, in: shape)
          .glassEffect(opaque ? .identity : .regular, in: shape)
      } else {
        field.background(Color(nsColor: .textBackgroundColor), in: shape)
      }
    }
    .overlay {
      shape.strokeBorder(edge, lineWidth: showsFocus ? (contrast == .increased ? 3 : 2) : (opaque ? 1 : 0.5))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: showsFocus)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
  }
}

/// Tabbed panes share one native tracking session. AppKit owns the thumb,
/// keyboard navigation and cancellation. Only a committed change writes back.
@available(macOS 14, *)
struct EverythingSegments<ID: Hashable>: View {
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  let label: String
  @Binding var selection: ID
  let options: [(ID, String)]

  init(_ label: String, selection: Binding<ID>, options: [(ID, String)]) {
    self.label = label
    _selection = selection
    self.options = options
  }

  var body: some View {
    let bar = NativeSegments(group: self).controlSize(.large).fixedSize(horizontal: false, vertical: true)
    if #available(macOS 27, *) {
      bar // The tabs role supplies its own moving glass selection.
    } else if #available(macOS 26, *) {
      bar.glassEffect(solid || contrast == .increased ? .identity : .regular, in: .capsule)
    } else {
      bar
    }
  }

  private struct NativeSegments: NSViewRepresentable {
    let group: EverythingSegments
    func makeCoordinator() -> Target { Target(group) }
    func makeNSView(context: Context) -> NSSegmentedControl {
      let control = NSSegmentedControl(labels: group.options.map(\.1), trackingMode: .selectOne,
        target: context.coordinator, action: #selector(Target.choose(_:)))
      if #available(macOS 27, *) { control.role = .tabs }
      if #available(macOS 26, *) { control.borderShape = .capsule }
      control.segmentDistribution = .fillEqually
      control.controlSize = .large
      control.setContentHuggingPriority(.defaultLow, for: .horizontal)
      return control
    }
    func updateNSView(_ control: NSSegmentedControl, context: Context) {
      context.coordinator.group = group
      if control.accessibilityLabel() != group.label { control.setAccessibilityLabel(group.label) }
      if control.segmentCount != group.options.count { control.segmentCount = group.options.count }
      for (i, option) in group.options.enumerated() where control.label(forSegment: i) != option.1 {
        control.setLabel(option.1, forSegment: i)
      }
      let index = group.options.firstIndex { $0.0 == group.selection } ?? -1
      if control.selectedSegment != index { control.selectedSegment = index }
      if control.isEnabled != context.environment.isEnabled { control.isEnabled = context.environment.isEnabled }
    }
    final class Target: NSObject {
      var group: EverythingSegments
      init(_ group: EverythingSegments) { self.group = group }
      @objc func choose(_ control: NSSegmentedControl) {
        let index = control.selectedSegment
        guard control.isEnabled, group.options.indices.contains(index) else { return }
        let value = group.options[index].0
        if group.selection != value { group.selection = value }
      }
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
struct ControlGlassGroup<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    if #available(macOS 26, *) {
      GlassEffectContainer(spacing: 6, content: content)
    } else {
      content()
    }
  }
}
