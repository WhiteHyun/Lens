import AppKit
import LensFoundation
import SwiftUI

public struct VariableTextField: NSViewRepresentable {
  public enum Style: Sendable {
    case plain
    case roundedBorder
  }

  static let font: NSFont = .monospacedSystemFont(ofSize: 12, weight: .regular)

  private let placeholder: LocalizedStringResource
  @Binding private var text: String
  private let prompt: String?
  private let style: Style
  private let isFocused: Binding<Bool>?
  let row: RowField?
  private let listGap: CGFloat
  private let identifier: String?
  private let onSubmit: (() -> Void)?

  @Environment(\.templateVariables) private var variables
  @Environment(\.isEnabled) private var isEnabled

  public init(
    _ placeholder: LocalizedStringResource,
    text: Binding<String>,
    prompt: String? = nil,
    style: Style = .roundedBorder,
    isFocused: Binding<Bool>? = nil,
    row: RowField? = nil,
    listGap: CGFloat = 4,
    accessibilityIdentifier: String? = nil,
    onSubmit: (() -> Void)? = nil,
  ) {
    self.placeholder = placeholder
    _text = text
    self.prompt = prompt
    self.style = style
    self.isFocused = isFocused
    self.row = row
    self.listGap = listGap
    identifier = accessibilityIdentifier
    self.onSubmit = onSubmit
  }

  public func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  public func makeNSView(context: Context) -> VariableNSTextField {
    let field = VariableNSTextField()
    field.font = Self.font
    field.isEditable = true
    field.isSelectable = true
    field.lineBreakMode = .byClipping
    field.cell?.wraps = false
    field.cell?.isScrollable = true
    switch style {
    case .plain:
      field.isBordered = false
      field.isBezeled = false
      field.drawsBackground = false
      field.focusRingType = .none

    case .roundedBorder:
      field.isBezeled = true
      field.bezelStyle = .roundedBezel
    }
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.delegate = context.coordinator
    field.target = context.coordinator
    field.action = #selector(Coordinator.submitted(_:))
    field.coordinator = context.coordinator
    context.coordinator.lineHeight = field.intrinsicContentSize.height
    context.coordinator.field = field
    context.coordinator.show(text)
    context.coordinator.completion.anchorView = field
    return field
  }

  public func updateNSView(_ field: VariableNSTextField, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    let name = catalogText(placeholder)
    let prompt = prompt ?? name
    if field.placeholderString != prompt {
      field.placeholderString = prompt
    }
    field.setAccessibilityLabel(name)
    field.setAccessibilityIdentifier(identifier)
    field.isEnabled = isEnabled

    let variablesChanged = coordinator.variables != variables
    coordinator.variables = variables
    coordinator.hover.variables = variables
    coordinator.completion.variables = variables
    coordinator.completion.environment = context.environment
    coordinator.completion.gap = listGap

    if field.stringValue != text, !coordinator.isRowGone {
      coordinator.show(text)
      coordinator.colorText()
    } else if variablesChanged || coordinator.coloredEnabled != isEnabled {
      coordinator.colorText()
    }
    coordinator.follow(isFocused?.wrappedValue)
    if let row {
      row.list.attach(field, as: row)
    }
  }

  public func sizeThatFits(_ proposal: ProposedViewSize, nsView _: VariableNSTextField, context: Context) -> CGSize? {
    let height = context.coordinator.lineHeight
    guard let width = proposal.width, width.isFinite else {
      return CGSize(width: 100, height: height)
    }
    return CGSize(width: max(width, 0), height: height)
  }

  public static func dismantleNSView(_ field: VariableNSTextField, coordinator: Coordinator) {
    coordinator.completion.dismiss()
    coordinator.hover.pointerExited()
    if let row = coordinator.parent.row {
      row.list.detach(field, from: row)
    }
  }

  public final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: VariableTextField
    weak var field: VariableNSTextField?
    let completion: VariableCompletionController = .init()
    let hover: VariableHover = .init()
    var variables: TemplateVariables?
    var lineHeight: CGFloat = 0
    private(set) var coloredEnabled = true
    private var knownText = ""
    var isRowGone: Bool {
      parent.row.map { !$0.list.contains($0) } ?? false
    }

    private var isEditing: Bool {
      field?.currentEditor() != nil
    }

    private var followedFocus: Bool?
    private var pendingReports = 0

    init(_ parent: VariableTextField) {
      self.parent = parent
    }

    func show(_ text: String) {
      guard let field else { return }
      knownText = text
      field.stringValue = text
      (field.currentEditor() as? VariableFieldEditor)?.forgetTyping()
    }

    func colorText() {
      guard let field else { return }
      coloredEnabled = field.isEnabled
      if let editor = field.currentEditor() as? NSTextView {
        VariableHighlight.apply(variables, to: editor)
      } else {
        field.showColored(field.isEnabled ? variables : nil)
      }
    }

    func follow(_ wanted: Bool?) {
      guard let wanted, pendingReports == 0, wanted != followedFocus else { return }
      followedFocus = wanted
      guard wanted != isEditing else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, let field, followedFocus == wanted, wanted != isEditing else { return }
        field.window?.makeFirstResponder(wanted ? field : nil)
      }
    }

    private func report(focused: Bool) {
      guard let binding = parent.isFocused, followedFocus != focused else { return }
      followedFocus = focused
      pendingReports += 1
      DispatchQueue.main.async { [weak self] in
        if binding.wrappedValue != focused {
          binding.wrappedValue = focused
        }
        self?.pendingReports -= 1
      }
    }

    func fieldBeganEditing() {
      report(focused: true)
      colorText()
    }

    public func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? VariableNSTextField else { return }
      let text = field.stringValue
      if text != knownText, !isRowGone {
        knownText = text
        parent.text = text
      }
      guard let editor = field.currentEditor() as? NSTextView else { return }
      VariableHighlight.apply(variables, to: editor)
      completion.textDidChange(in: editor)
    }

    func editorSelectionChanged(_ editor: NSTextView) {
      completion.selectionDidChange(in: editor)
    }

    public func controlTextDidEndEditing(_: Notification) {
      completion.dismiss()
      hover.pointerExited()
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if !isEditing, field?.wasHiddenWithKeys != true {
          report(focused: false)
        }
        colorText()
      }
    }

    func fieldCameIntoSight() {
      if !isEditing {
        report(focused: false)
      }
    }

    public func control(_: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
      if completion.handle(commandSelector) {
        return true
      }
      guard let row = parent.row, let editor = textView as? VariableFieldEditor else { return false }
      if editor.hasMarkedText() {
        return commandSelector == #selector(NSResponder.insertNewline(_:))
      }
      return row.list.handle(commandSelector, isHeld: editor.isKeyHeld, in: row)
    }

    func paste(_ text: String) -> Bool {
      guard let row = parent.row else { return false }
      return row.list.paste(text, into: row)
    }

    @objc
    func submitted(_: Any?) {
      parent.onSubmit?()
    }
  }
}

public final class VariableNSTextField: NSTextField {
  weak var coordinator: VariableTextField.Coordinator?
  private var trackingArea: NSTrackingArea?
  private var textWhenHidden: String?
  private var cameIntoSight = false

  var wasHiddenWithKeys: Bool {
    textWhenHidden != nil
  }

  public override class var cellClass: AnyClass? {
    get { VariableTextFieldCell.self }
    set {
    }
  }

  private(set) lazy var editor: VariableFieldEditor = {
    let editor = VariableFieldEditor.make()
    editor.isFieldEditor = true
    editor.allowsUndo = true
    editor.isRichText = false
    editor.owner = self
    // AppKit: drops a selector-based observation with its object.
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(editorSelectionChanged(_:)),
      name: NSTextView.didChangeSelectionNotification,
      object: editor,
    )
    return editor
  }()

  @objc
  private func editorSelectionChanged(_ notification: Notification) {
    guard let editor = notification.object as? NSTextView else { return }
    coordinator?.editorSelectionChanged(editor)
  }

  private var idleAttributes: [NSAttributedString.Key: Any] {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byClipping
    return [
      .font: font ?? VariableTextField.font,
      .foregroundColor: NSColor.controlTextColor,
      .paragraphStyle: paragraph,
    ]
  }

  func showColored(_ variables: TemplateVariables?) {
    let text = stringValue
    guard let variables, !RequestVariables.variableTokens(in: text).isEmpty else {
      stringValue = text
      return
    }
    attributedStringValue = VariableHighlight.attributedString(text, variables: variables, attributes: idleAttributes)
  }

  public override func becomeFirstResponder() -> Bool {
    let text = stringValue
    stringValue = text
    let goesOn = textWhenHidden == text
    textWhenHidden = nil
    guard editor.keepingTyping({ super.becomeFirstResponder() }) else {
      coordinator?.colorText()
      return false
    }
    if !goesOn {
      editor.forgetTyping()
    }
    coordinator?.fieldBeganEditing()
    return true
  }

  public override func viewDidHide() {
    super.viewDidHide()
    textWhenHidden = currentEditor() == nil ? nil : stringValue
    coordinator?.hover.pointerExited()
  }

  public override func viewDidUnhide() {
    super.viewDidUnhide()
    cameIntoSight = true
    needsLayout = true
  }

  public override func layout() {
    super.layout()
    if cameIntoSight {
      cameIntoSight = false
      coordinator?.fieldCameIntoSight()
    }
  }

  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil, let row = coordinator?.parent.row {
      row.list.arrived(row)
    }
  }

  public override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil,
    )
    addTrackingArea(area)
    trackingArea = area
  }

  func idleVariableRects() -> [(name: String, rect: NSRect)] {
    guard let cell else { return [] }
    let text = stringValue as NSString
    let attributes: [NSAttributedString.Key: Any] = [.font: font ?? VariableTextField.font]
    let start = cell.titleRect(forBounds: bounds).minX + 2
    return RequestVariables.variableTokens(in: stringValue).compactMap { token in
      let before = (text.substring(to: token.range.location) as NSString).size(withAttributes: attributes).width
      let width = (text.substring(with: token.range) as NSString).size(withAttributes: attributes).width
      let rect = NSRect(x: start + before, y: bounds.minY, width: width, height: bounds.height)
      return rect.intersects(bounds) ? (token.name, rect.intersection(bounds)) : nil
    }
  }

  public override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    guard currentEditor() == nil, let hover = coordinator?.hover else { return }
    let point = convert(event.locationInWindow, from: nil)
    if let variable = idleVariableRects().first(where: { $0.rect.contains(point) }) {
      hover.pointerEntered(variable.name, over: variable.rect, of: self)
    } else {
      hover.pointerExited()
    }
  }

  public override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    if currentEditor() == nil {
      coordinator?.hover.pointerExited()
    }
  }
}

final class VariableTextFieldCell: NSTextFieldCell {
  override func fieldEditor(for controlView: NSView) -> NSTextView? {
    (controlView as? VariableNSTextField)?.editor
  }
}

final class VariableFieldEditor: NSTextView {
  weak var owner: VariableNSTextField?
  private var hoverArea: NSTrackingArea?
  private var ownedStorage: NSTextStorage?
  private let typing: UndoManager = .init()
  private var standIn: UndoManager?
  private var undoneAround: [UndoManager] = []
  private(set) var isKeyHeld = false

  static func make() -> VariableFieldEditor {
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    storage.addLayoutManager(layoutManager)
    let container = NSTextContainer(
      size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    )
    layoutManager.addTextContainer(container)
    let editor = VariableFieldEditor(frame: .zero, textContainer: container)
    editor.ownedStorage = storage
    return editor
  }

  override func keyDown(with event: NSEvent) {
    isKeyHeld = event.isARepeat
    defer { isKeyHeld = false }
    super.keyDown(with: event)
  }

  override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    if let text = pasteboard.string(forType: .string), owner?.coordinator?.paste(text) == true {
      return true
    }
    return super.readSelection(from: pasteboard, type: type)
  }

  override var undoManager: UndoManager? {
    standIn ?? typing
  }

  func forgetTyping() {
    breakUndoCoalescing()
    typing.removeAllActions()
    undoneAround = []
  }

  func keepingTyping<Result>(_ change: () -> Result) -> Result {
    standIn = UndoManager()
    defer { standIn = nil }
    return change()
  }

  @objc
  func undo(_: Any?) {
    keepComposition()
    guard let history = undoHistory else { return }
    if history !== typing {
      undoneAround.append(history)
    }
    history.undo()
  }

  @objc
  func redo(_: Any?) {
    keepComposition()
    guard let history = redoHistory else { return }
    if history === undoneAround.last {
      undoneAround.removeLast()
    }
    history.redo()
  }

  override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.action {
    case #selector(undo(_:)):
      menuItem.title = (undoHistory ?? typing).undoMenuItemTitle
      return undoHistory != nil

    case #selector(redo(_:)):
      menuItem.title = (redoHistory ?? typing).redoMenuItemTitle
      return redoHistory != nil

    default:
      return super.validateMenuItem(menuItem)
    }
  }

  private var histories: [UndoManager] {
    [typing, owner?.undoManager, window?.undoManager].compactMap(\.self)
  }

  private var undoHistory: UndoManager? {
    histories.first(where: \.canUndo)
  }

  private var redoHistory: UndoManager? {
    (undoneAround.suffix(1) + histories).first(where: \.canRedo)
  }

  private func keepComposition() {
    guard hasMarkedText() else { return }
    unmarkText()
    inputContext?.discardMarkedText()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea {
      removeTrackingArea(hoverArea)
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil,
    )
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    owner?.coordinator?.hover.pointerMoved(to: convert(event.locationInWindow, from: nil), in: self)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    owner?.coordinator?.hover.pointerExited()
  }
}
