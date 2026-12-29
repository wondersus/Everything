import AppKit
import SwiftUI

@available(macOS 14, *)
extension View {
  @ViewBuilder func everythingButtonStyle(prominent: Bool = false, shape: ButtonBorderShape = .capsule) -> some View {
    let button = self.buttonBorderShape(shape)
    if #available(macOS 26, *) {
      if prominent { button.buttonStyle(.glassProminent) }
      else { button.buttonStyle(.glass) }
    } else if shape == .circle {
      button.buttonStyle(CompatibleIconStyle(prominent: prominent))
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

  @ViewBuilder func everythingSearchMaterial(opaque: Bool) -> some View {
    if #available(macOS 27, *) {
      self.glassEffect(opaque ? .identity : .regular, in: .capsule)
    } else if #available(macOS 26, *) {
      self // The native search field owns the glass on Tahoe.
    } else if opaque {
      self
    } else {
      self.background(Color(nsColor: .textBackgroundColor), in: Capsule())
        .overlay { Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1).allowsHitTesting(false) }
    }
  }
}

// Older SDKs choose a different bezel height for a bordered button in a Form.
@available(macOS 14, *)
private struct CompatibleIconStyle: ButtonStyle {
  let prominent: Bool
  @Environment(\.controlSize) private var size
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorSchemeContrast) private var contrast
  func makeBody(configuration: Configuration) -> some View {
    let side: CGFloat = size == .large ? 38 : FieldMetrics.height
    configuration.label
      .frame(width: side, height: side)
      .foregroundStyle(prominent ? Color(nsColor: .selectedMenuItemTextColor) : .primary)
      .background(prominent ? Color(nsColor: .selectedContentBackgroundColor) : Color(nsColor: .textBackgroundColor), in: Circle())
      .overlay {
        Circle().strokeBorder(contrast == .increased ? Color.primary : Color(nsColor: .separatorColor))
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
      .opacity(enabled ? (configuration.isPressed ? 0.66 : 1) : 0.45)
  }
}

// Put the hit area inside the label. A borderless action still needs to respond at its edges.
@available(macOS 14, *)
struct InlineIconButton: View {
  let symbol: String
  var size: CGFloat = 24
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).frame(width: size, height: size).contentShape(Rectangle())
    }.buttonStyle(.borderless).buttonBorderShape(.circle)
  }
}

struct InlineTextAction: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title).foregroundStyle(Color(nsColor: .linkColor))
        .padding(.horizontal, 9).frame(minHeight: 24).contentShape(Rectangle())
    }.buttonStyle(.borderless).controlSize(.small).fixedSize()
  }
}

@available(macOS 14, *)
enum FieldMetrics {
  static let height: CGFloat = 30
  static let settingsPickerWidth: CGFloat = 112
  // Regular glass buttons add four points on both sides of their label.
  static let labelHeight = height - 8
}

@available(macOS 14, *)
struct FieldAction: View {
  let title: String
  var prominent = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title).fixedSize().frame(minHeight: FieldMetrics.labelHeight)
    }
    .everythingButtonStyle(prominent: prominent).controlSize(.regular)
  }
}

// Keep native menu tracking and keyboard handling, including the entire hit
// rectangle. Only the painted label and arrows need extra capsule padding.
@available(macOS 14, *)
private final class PopupCell: NSPopUpButtonCell {
  override func draw(withFrame frame: NSRect, in view: NSView) {
    let rect = view.alignmentRect(forFrame: frame)
    super.draw(withFrame: rect.insetBy(dx: 4, dy: 0), in: view)
  }
}

@available(macOS 14, *)
extension NSPopUpButton {
  // Configure before adding titles. Replacing a cell also replaces its menu.
  func prepareForPanel() {
    cell = PopupCell(textCell: "", pullsDown: false)
    isBordered = false
    autoenablesItems = false
    font = BrandType.native(14)
  }
}

@available(macOS 14, *)
struct EverythingPicker<Value: Hashable>: View {
  let label: String
  @Binding var selection: Value
  let options: [(Value, String)]
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  private var solid: Bool {
    if #available(macOS 26, *) { return reduceTransparency || contrast == .increased }
    return true
  }

  var body: some View {
    // A menu-style Picker retains its flat bezel even with .buttonStyle(.glass).
    // Let the native control own the menu and SwiftUI own a single surface.
    let menu = Popup(group: self)
      .frame(maxWidth: .infinity).frame(height: FieldMetrics.height)
      .background(solid ? Color(nsColor: .textBackgroundColor) : .clear, in: Capsule())
    Group {
      if #available(macOS 26, *) {
        menu.glassEffect(solid ? .identity : .regular.interactive(), in: .capsule)
      } else {
        menu
      }
    }
    .overlay {
      if solid {
        Capsule().strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false)
      }
    }
  }

  private struct Popup: NSViewRepresentable {
    let group: EverythingPicker
    func makeCoordinator() -> Target { Target(group) }
    func makeNSView(context: Context) -> NSPopUpButton {
      let popup = NSPopUpButton(frame: .zero, pullsDown: false)
      popup.prepareForPanel()
      popup.action = #selector(Target.choose(_:))
      popup.target = context.coordinator
      popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
      return popup
    }
    func updateNSView(_ popup: NSPopUpButton, context: Context) {
      context.coordinator.group = group
      if popup.accessibilityLabel() != group.label {
        popup.setAccessibilityLabel(group.label)
        popup.cell?.setAccessibilityLabel(group.label)
      }
      let titles = group.options.map(\.1)
      if popup.itemTitles != titles {
        popup.removeAllItems()
        popup.addItems(withTitles: titles)
      }
      let index = group.options.firstIndex { $0.0 == group.selection } ?? -1
      if popup.indexOfSelectedItem != index { popup.selectItem(at: index) }
      if popup.isEnabled != context.environment.isEnabled { popup.isEnabled = context.environment.isEnabled }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
      CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width + 8, height: FieldMetrics.height)
    }
    final class Target: NSObject {
      var group: EverythingPicker
      init(_ group: EverythingPicker) { self.group = group }
      @objc func choose(_ popup: NSPopUpButton) {
        let i = popup.indexOfSelectedItem
        guard popup.isEnabled, group.options.indices.contains(i), group.selection != group.options[i].0
        else { return }
        group.selection = group.options[i].0
      }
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
      .frame(minHeight: size == .small ? 26 : FieldMetrics.height)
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
