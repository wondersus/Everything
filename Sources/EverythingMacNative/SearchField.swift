import AppKit
import SwiftUI

final class QueryTextField: NSTextField {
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
      icon.leadingAnchor.constraint(equalTo: leadingAnchor),
      icon.widthAnchor.constraint(equalToConstant: 18),
      icon.heightAnchor.constraint(equalToConstant: 18),
      editor.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
      editor.trailingAnchor.constraint(equalTo: clear.leadingAnchor, constant: -8),
      clear.trailingAnchor.constraint(equalTo: trailingAnchor),
      clear.widthAnchor.constraint(equalToConstant: 28),
      clear.heightAnchor.constraint(equalToConstant: 28),
      hint.centerXAnchor.constraint(equalTo: clear.centerXAnchor),
    ])
    showClear(false)
  }
  required init?(coder: NSCoder) { nil }

  func showClear(_ visible: Bool) {
    prompt.isHidden = visible
    clear.isHidden = !visible
    hint.isHidden = visible
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(editor)
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let target = super.hitTest(point)
    return target === icon || target === hint || target === prompt ? self : target
  }
}

struct SearchField: NSViewRepresentable {
  @Binding var text: String
  let placeholder: String
  var symbol = "magnifyingglass"
  let accessibilityLabel: String
  var onEdit: () -> Void = {}
  var onSubmit: () -> Void = {}
  var onFocus: (Bool) -> Void = { _ in }
  var focus: (((@escaping () -> Void)) -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> QueryInputView {
    let view = QueryInputView(symbol: symbol)
    let coordinator = context.coordinator
    coordinator.input = view
    view.editor.focusChanged = { [weak coordinator] in coordinator?.parent.onFocus($0) }
    view.editor.delegate = coordinator
    view.editor.target = coordinator
    view.editor.action = #selector(Coordinator.submit(_:))
    view.clear.target = coordinator
    view.clear.action = #selector(Coordinator.clear(_:))
    focus?({ [weak view] in
      guard let view else { return }
      view.window?.makeFirstResponder(view.editor)
    })
    return view
  }

  func updateNSView(_ view: QueryInputView, context: Context) {
    context.coordinator.parent = self
    let field = view.editor
    if !field.isComposing {
      if field.stringValue != text { field.stringValue = text }
      view.showClear(!text.isEmpty)
    }
    if view.prompt.stringValue != placeholder {
      view.prompt.stringValue = placeholder
      field.setAccessibilityPlaceholderValue(placeholder)
    }
    field.setAccessibilityLabel(accessibilityLabel)
    field.isEnabled = context.environment.isEnabled
    view.clear.isEnabled = field.isEnabled
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: SearchField
    weak var input: QueryInputView?
    init(_ parent: SearchField) { self.parent = parent }
    func controlTextDidBeginEditing(_ notification: Notification) { parent.onFocus(true) }
    func controlTextDidEndEditing(_ notification: Notification) { parent.onFocus(false) }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? QueryTextField else { return }
      input?.showClear(!(field.currentEditor()?.string ?? field.stringValue).isEmpty)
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
      input.showClear(false)
      parent.text = ""
      parent.onEdit()
      input.window?.makeFirstResponder(input.editor)
    }
  }
}

extension NSTextField {
  var isComposing: Bool { (currentEditor() as? NSTextView)?.hasMarkedText() == true }
}
