import AppKit
import Combine
import SwiftUI

private final class QueryTextCell: NSTextFieldCell {
  private var editorChanges: AnyCancellable?

  override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
    let editor = super.setUpFieldEditorAttributes(textObj)
    guard let storage = (editor as? NSTextView)?.textStorage else {
      editorChanges = nil
      return editor
    }
    // IMEs edit this storage before the control reports a committed change.
    editorChanges = NotificationCenter.default.publisher(
      for: NSTextStorage.didProcessEditingNotification, object: storage
    ).sink { [weak self] _ in
      guard storage.editedMask.contains(.editedCharacters) else { return }
      (self?.controlView?.superview as? QueryInputView)?.updateAccessories(hasText: storage.length > 0)
    }
    return editor
  }

  override func endEditing(_ textObj: NSText) {
    editorChanges = nil
    super.endEditing(textObj)
  }

  override func drawInterior(withFrame frame: NSRect, in view: NSView) {
    // With the bundled 17 pt font, the resting cell draws 3 pt above the active field
    // editor. Move its painting only. Caret, marked text and text selection use AppKit.
    let resting = (view as? NSTextField)?.currentEditor() == nil
    let shift: CGFloat = resting && font?.fontName == BrandFace.regular.postScriptName ? 3 : 0
    super.drawInterior(withFrame: frame.offsetBy(dx: 0, dy: view.isFlipped ? shift : -shift), in: view)
  }
}

final class QueryTextField: NSTextField {
  override class var cellClass: AnyClass? {
    get { QueryTextCell.self }
    set { super.cellClass = newValue }
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isEnabled }
  var focusChanged: ((Bool) -> Void)?
  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.focusChanged?(self.window?.firstResponder === self || self.currentEditor() != nil)
      }
    }
    return accepted
  }
}

/// One coordinate space owns the icon, native editor and trailing action in every input state.
final class QueryInputView: NSView {
  static let height: CGFloat = 40
  var drawSearchBackground = false
  override func draw(_ dirtyRect: NSRect) {
    guard drawSearchBackground else { return }
    let focused = window?.isKeyWindow == true && editor.currentEditor() != nil
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    let width: CGFloat = focused ? (contrast ? 3 : 2) : 1
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2),
      xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    NSColor.textBackgroundColor.setFill()
    path.fill()
    path.lineWidth = width
    (focused ? NSColor.keyboardFocusIndicatorColor : (contrast ? .labelColor : .separatorColor)).setStroke()
    path.stroke()
  }
  let icon = NSImageView()
  let editor = QueryTextField()
  let prompt = NSTextField(labelWithString: "")
  let clear = NSButton()
  let hint = NSTextField(labelWithString: "⌘F")

  init(symbol: String) {
    super.init(frame: .zero)
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
    icon.contentTintColor = .secondaryLabelColor
    icon.setAccessibilityElement(false)
    prompt.font = BrandType.native(17)
    prompt.textColor = .labelColor
    prompt.maximumNumberOfLines = 1
    prompt.lineBreakMode = .byTruncatingTail
    prompt.setAccessibilityElement(false)
    prompt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    prompt.translatesAutoresizingMaskIntoConstraints = false
    addSubview(prompt)
    editor.isBezeled = false
    editor.drawsBackground = false
    editor.focusRingType = .none
    editor.font = BrandType.native(17)
    editor.cell?.usesSingleLineMode = true
    editor.cell?.wraps = false
    editor.cell?.isScrollable = true
    editor.cell?.sendsActionOnEndEditing = false
    editor.lineBreakMode = .byTruncatingTail
    editor.setAccessibilitySubrole(.searchField)
    editor.setContentHuggingPriority(.defaultLow, for: .horizontal)
    editor.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    clear.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
    clear.imagePosition = .imageOnly
    clear.bezelStyle = .accessoryBarAction
    clear.isBordered = false
    clear.contentTintColor = .secondaryLabelColor
    clear.toolTip = "清除搜索"
    clear.setAccessibilityLabel("清除搜索")
    hint.font = BrandType.native(11, .medium)
    hint.textColor = .secondaryLabelColor
    hint.alignment = .center
    hint.setAccessibilityElement(false)
    for child in [icon, editor, hint, clear] {
      child.translatesAutoresizingMaskIntoConstraints = false
      addSubview(child)
      child.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      // Both lanes start at the same insertion edge. The transparent native editor stays
      // above the prompt, keeping its insertion caret and input-method geometry fixed.
      prompt.leadingAnchor.constraint(equalTo: editor.leadingAnchor),
      prompt.trailingAnchor.constraint(equalTo: editor.trailingAnchor),
      prompt.centerYAnchor.constraint(equalTo: centerYAnchor),
      icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
      icon.widthAnchor.constraint(equalToConstant: 18),
      icon.heightAnchor.constraint(equalToConstant: 18),
      editor.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
      editor.trailingAnchor.constraint(equalTo: clear.leadingAnchor, constant: -8),
      clear.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
      clear.widthAnchor.constraint(equalToConstant: 28),
      clear.heightAnchor.constraint(equalToConstant: 28),
      hint.centerXAnchor.constraint(equalTo: clear.centerXAnchor),
    ])
    clear.isHidden = true
  }
  required init?(coder: NSCoder) { nil }

  func updateAccessories(hasText: Bool) {
    guard prompt.isHidden != hasText else { return }
    prompt.isHidden = hasText
    clear.isHidden = !hasText
    hint.isHidden = hasText
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { editor.isEnabled }
  override func mouseDown(with event: NSEvent) {
    guard editor.isEnabled, let window else { return }
    if !NSApp.isActive || !window.isKeyWindow {
      if #available(macOS 14, *) { NSApp.activate() }
      else { NSApp.activate(ignoringOtherApps: true) }
      window.makeKeyAndOrderFront(nil)
    }
    window.makeFirstResponder(editor)
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let target = super.hitTest(point)
    return target === icon || target === hint || target === prompt ? self : target
  }
}

@available(macOS 14, *)
struct SearchField: NSViewRepresentable {
  static let height = QueryInputView.height

  @Binding var text: String
  let placeholder: String
  var symbol = "magnifyingglass"
  let accessibilityLabel: String
  var onEdit: () -> Void = {}
  var onSubmit: () -> Void = {}
  var onFocus: (Bool) -> Void = { _ in }
  var onCreate: (QueryTextField) -> Void = { _ in }

  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSView {
    let view = QueryInputView(symbol: symbol)
    let coordinator = context.coordinator
    coordinator.input = view
    view.editor.focusChanged = { [weak coordinator] in coordinator?.parent.onFocus($0) }
    view.editor.delegate = coordinator
    view.editor.target = coordinator
    view.editor.action = #selector(Coordinator.submit(_:))
    view.clear.target = coordinator
    view.clear.action = #selector(Coordinator.clear(_:))
    onCreate(view.editor)
    if #available(macOS 27, *) { return view }
    if #available(macOS 26, *) {
      // Keep the editor inside AppKit's glass compositing layer on Tahoe.
      let glass = NSGlassEffectView(frame: .zero)
      glass.cornerRadius = Self.height / 2
      glass.contentView = view
      return glass
    }
    return view
  }

  func updateNSView(_: NSView, context: Context) {
    context.coordinator.parent = self
    guard let view = context.coordinator.input else { return }
    let field = view.editor
    if !field.isComposing, field.stringValue != text { field.stringValue = text }
    view.updateAccessories(hasText: !(field.currentEditor()?.string ?? field.stringValue).isEmpty)
    if view.prompt.stringValue != placeholder {
      view.prompt.stringValue = placeholder
      field.setAccessibilityPlaceholderValue(placeholder)
    }
    if field.accessibilityLabel() != accessibilityLabel { field.setAccessibilityLabel(accessibilityLabel) }
    if field.isEnabled != context.environment.isEnabled {
      field.isEnabled = context.environment.isEnabled
      view.clear.isEnabled = field.isEnabled
      view.prompt.isEnabled = field.isEnabled
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: SearchField
    weak var input: QueryInputView?
    init(_ parent: SearchField) { self.parent = parent }
    func controlTextDidBeginEditing(_ notification: Notification) { parent.onFocus(true) }
    func controlTextDidEndEditing(_ notification: Notification) {
      if let field = notification.object as? QueryTextField {
        input?.updateAccessories(hasText: !field.stringValue.isEmpty)
      }
      parent.onFocus(false)
    }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? QueryTextField else { return }
      guard !field.isComposing else { return }
      parent.text = field.stringValue
      parent.onEdit()
    }
    @objc func submit(_ sender: QueryTextField) {
      guard !sender.isComposing else { return }
      parent.text = sender.stringValue
      parent.onSubmit()
    }
    @objc func clear(_ sender: NSButton) {
      guard let input else { return }
      input.editor.stringValue = ""
      input.updateAccessories(hasText: false)
      parent.text = ""
      parent.onEdit()
      input.window?.makeFirstResponder(input.editor)
    }
  }
}

extension NSTextField {
  var isComposing: Bool { (currentEditor() as? NSTextView)?.hasMarkedText() == true }
}
