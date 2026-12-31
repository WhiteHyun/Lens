import AppKit
import LensFoundation
import SwiftUI
import SyntaxHighlightUI
import VariableFieldUI

public struct CodeTextEditor: NSViewRepresentable {
  @Binding var text: String
  var format: CodeEditorFormat = .text
  var document: AnyHashable?
  var peerCarets: [Int]
  var onCaret: ((Int?, Bool) -> Void)?
  var contentHeightLimit: CGFloat
  var onContentHeightChange: ((CGFloat) -> Void)?
  var controller: CodeTextEditorController?

  public init(
    text: Binding<String>,
    format: CodeEditorFormat = .text,
    document: AnyHashable? = nil,
    peerCarets: [Int] = [],
    onCaret: ((Int?, Bool) -> Void)? = nil,
    contentHeightLimit: CGFloat = 0,
    onContentHeightChange: ((CGFloat) -> Void)? = nil,
  ) {
    _text = text
    self.format = format
    self.document = document
    self.peerCarets = peerCarets
    self.onCaret = onCaret
    self.contentHeightLimit = contentHeightLimit
    self.onContentHeightChange = onContentHeightChange
  }

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.templateVariables) private var variables

  func controlled(by controller: CodeTextEditorController) -> Self {
    var editor = self
    editor.controller = controller
    return editor
  }

  public func makeCoordinator() -> Coordinator {
    Coordinator(text: $text)
  }

  public func makeNSView(context: Context) -> NSScrollView {
    let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    textContainer.widthTracksTextView = true
    textContainer.lineFragmentPadding = 8

    let layoutManager = NSLayoutManager()
    layoutManager.addTextContainer(textContainer)

    let textStorage = NSTextStorage()
    textStorage.addLayoutManager(layoutManager)

    let textView = CodeNSTextView(frame: .zero, textContainer: textContainer)
    textView.isEditable = context.environment.isEnabled
    textView.peerCarets = peerCarets
    context.coordinator.onCaret = onCaret
    textView.isSelectable = true
    textView.allowsUndo = true
    textView.isRichText = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    textView.textColor = .labelColor
    textView.backgroundColor = .clear
    textView.drawsBackground = false
    textView.textContainerInset = NSSize(width: 0, height: 10)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.delegate = context.coordinator
    textView.string = text
    context.coordinator.document = document
    if document != nil {
      context.coordinator.documentUndoManager = UndoManager()
    }

    let scrollView = NSScrollView()
    scrollView.documentView = textView
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder

    let ruler = CodeLineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
    ruler.clientView = textView
    ruler.textView = textView
    ruler.ruleThickness = CodeLineNumberRulerView.minimumThickness
    scrollView.verticalRulerView = ruler
    scrollView.hasVerticalRuler = true
    scrollView.rulersVisible = true
    scrollView.contentView.postsBoundsChangedNotifications = true

    NotificationCenter.default.addObserver(
      context.coordinator,
      selector: #selector(Coordinator.boundsDidChange(_:)),
      name: NSView.boundsDidChangeNotification,
      object: scrollView.contentView,
    )

    scrollView.contentView.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(
      context.coordinator,
      selector: #selector(Coordinator.shownFrameDidChange(_:)),
      name: NSView.frameDidChangeNotification,
      object: scrollView.contentView,
    )

    textView.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(
      context.coordinator,
      selector: #selector(Coordinator.textFrameDidChange(_:)),
      name: NSView.frameDidChangeNotification,
      object: textView,
    )

    context.coordinator.textView = textView
    controller?.textView = textView
    context.coordinator.rulerView = ruler
    textView.completion = context.coordinator.completion
    textView.hover = context.coordinator.hover
    context.coordinator.completion.environment = context.environment
    context.coordinator.setVariables(variables)
    context.coordinator.contentHeightLimit = contentHeightLimit
    context.coordinator.onContentHeightChange = onContentHeightChange
    context.coordinator.render(format: format, colorScheme: colorScheme, preservingSelection: false)
    if document != nil {
      textView.setSelectedRange(NSRange(location: 0, length: 0))
    }
    context.coordinator.reportContentHeight()
    return scrollView
  }

  public func updateNSView(_ scrollView: NSScrollView, context: Context) {
    guard let textView = scrollView.documentView as? CodeNSTextView else { return }
    context.coordinator.text = $text
    controller?.textView = textView
    context.coordinator.onCaret = onCaret
    textView.isEditable = context.environment.isEnabled
    textView.peerCarets = peerCarets
    if context.coordinator.document != document {
      context.coordinator.document = document
      context.coordinator.show(text, in: textView)
    }
    if onCaret != nil, textView.hasMarkedText() {
      return
    }
    if textView.string != text {
      let old = textView.string
      let selectedRanges = textView.selectedRanges
      textView.string = text
      textView.forgetUndo()
      textView.selectedRanges = selectedRanges.compactMap { rangeValue in
        let range = rangeValue.rangeValue
        if onCaret != nil {
          return NSValue(range: Self.rebased(range, from: old, to: text))
        }
        let location = min(range.location, (text as NSString).length)
        return NSValue(range: NSRange(location: location, length: 0))
      }
    }
    context.coordinator.render(format: format, colorScheme: colorScheme)
    context.coordinator.completion.environment = context.environment
    context.coordinator.setVariables(variables)
    context.coordinator.contentHeightLimit = contentHeightLimit
    context.coordinator.onContentHeightChange = onContentHeightChange
    context.coordinator.reportContentHeight()
  }

  static func rebased(_ range: NSRange, from before: String, to after: String) -> NSRange {
    let prefix = zip(before, after).prefix { $0 == $1 }.count
    let suffix = zip(before.dropFirst(prefix).reversed(), after.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
    let start = before.prefix(prefix).utf16.count
    let oldEnd = before.dropLast(suffix).utf16.count
    let newEnd = after.dropLast(suffix).utf16.count
    func adjusted(_ offset: Int) -> Int {
      if offset < start {
        return offset
      }
      if offset < oldEnd {
        return newEnd
      }
      return min(after.utf16.count, offset - oldEnd + newEnd)
    }
    let lower = adjusted(range.location)
    return NSRange(location: lower, length: max(0, adjusted(NSMaxRange(range)) - lower))
  }

  public static func dismantleNSView(_: NSScrollView, coordinator: Coordinator) {
    coordinator.cancelPendingHighlight()
    coordinator.completion.dismiss()
    coordinator.hover.pointerExited()
    NotificationCenter.default.removeObserver(coordinator)
  }

  public final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    var onCaret: ((Int?, Bool) -> Void)?
    weak var textView: NSTextView?
    weak var rulerView: CodeLineNumberRulerView?
    var document: AnyHashable?
    var documentUndoManager: UndoManager?
    private var pendingHighlight: Task<Void, Never>?
    private var isApplyingAttributes = false
    private var renderedText: String?
    private var renderedFormat: CodeEditorFormat?
    private var renderedColorScheme: ColorScheme?
    var contentHeightLimit: CGFloat = 0
    var onContentHeightChange: ((CGFloat) -> Void)?
    private var reportedContentHeight: CGFloat?
    private var shownHeight: CGFloat = 0
    let completion: VariableCompletionController = .init()
    let hover: VariableHover = .init()
    private var variables: TemplateVariables?

    init(text: Binding<String>) {
      self.text = text
    }

    func setVariables(_ variables: TemplateVariables?) {
      completion.variables = variables
      hover.variables = variables
      guard variables != self.variables else { return }
      self.variables = variables
      if let textView {
        VariableHighlight.apply(variables, to: textView)
      }
    }

    func show(_ text: String, in textView: CodeNSTextView) {
      isApplyingAttributes = true
      defer { isApplyingAttributes = false }
      cancelPendingHighlight()
      completion.dismiss()
      if textView.hasMarkedText() {
        textView.unmarkText()
        textView.inputContext?.discardMarkedText()
      }
      textView.string = text
      documentUndoManager = UndoManager()
      textView.setSelectedRange(NSRange(location: 0, length: 0))
      textView.scroll(.zero)
      renderedText = nil
    }

    public func undoManager(for _: NSTextView) -> UndoManager? {
      documentUndoManager
    }

    public func textDidChange(_ notification: Notification) {
      guard !isApplyingAttributes, let textView = notification.object as? NSTextView else { return }
      reportCaret(in: textView)
      text.wrappedValue = textView.string
      rulerView?.needsDisplay = true
      scheduleHighlight()
      reportContentHeight()
      completion.textDidChange(in: textView)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
      guard !isApplyingAttributes, let textView = notification.object as? NSTextView else { return }
      completion.selectionDidChange(in: textView)
      if onCaret != nil {
        Task { @MainActor [weak self, weak textView] in
          guard let self, let textView, textView.window?.firstResponder === textView else { return }
          reportCaret(in: textView)
        }
      }
    }

    private func reportCaret(in view: NSTextView) {
      guard let onCaret else { return }
      let composing = view.hasMarkedText()
      onCaret(composing ? nil : NSMaxRange(view.selectedRange()), composing)
    }

    @objc
    func textFrameDidChange(_: Notification) {
      reportContentHeight()
    }

    func reportContentHeight() {
      guard
        let onContentHeightChange, contentHeightLimit > 0, let textView,
        let layoutManager = textView.layoutManager, let container = textView.textContainer
      else { return }
      let measured = NSRect(x: 0, y: 0, width: container.size.width, height: contentHeightLimit)
      layoutManager.ensureLayout(forBoundingRect: measured, in: container)
      let laidOut = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
      let height = min(laidOut.rounded(.up), contentHeightLimit)
      guard height != reportedContentHeight else { return }
      reportedContentHeight = height
      DispatchQueue.main.async { onContentHeightChange(height) }
    }

    @objc
    func boundsDidChange(_: Notification) {
      rulerView?.needsDisplay = true
    }

    @objc
    func shownFrameDidChange(_: Notification) {
      guard let textView = textView as? CodeNSTextView, let shown = textView.enclosingScrollView?.contentView else {
        return
      }
      let lost = shownHeight - shown.bounds.height
      shownHeight = shown.bounds.height
      guard
        lost > 0, onContentHeightChange == nil, textView.window?.firstResponder === textView,
        let row = textView.caretRow(above: shown.documentVisibleRect.maxY + lost + 1), shownHeight >= row.height
      else { return }
      let hidden = row.maxY - shown.documentVisibleRect.maxY
      if hidden > 0 {
        shown.scroll(to: NSPoint(x: shown.bounds.minX, y: shown.bounds.minY + hidden))
        textView.enclosingScrollView?.reflectScrolledClipView(shown)
      }
      textView.showInPage(row)
    }

    func render(
      format: CodeEditorFormat,
      colorScheme: ColorScheme,
      preservingSelection: Bool = true,
    ) {
      guard let textView else { return }
      guard renderedText != textView.string || renderedFormat != format || renderedColorScheme != colorScheme else {
        return
      }

      pendingHighlight?.cancel()
      applyHighlight(format: format, colorScheme: colorScheme, preservingSelection: preservingSelection)
    }

    func cancelPendingHighlight() {
      pendingHighlight?.cancel()
      pendingHighlight = nil
    }

    private func scheduleHighlight() {
      pendingHighlight?.cancel()
      pendingHighlight = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled, let self else { return }
        let format = renderedFormat ?? .text
        let colorScheme = renderedColorScheme ?? .light
        applyHighlight(format: format, colorScheme: colorScheme)
      }
    }

    @MainActor
    private func applyHighlight(
      format: CodeEditorFormat,
      colorScheme: ColorScheme,
      preservingSelection: Bool = true,
    ) {
      guard let textView, let textStorage = textView.textStorage else { return }
      guard !textView.hasMarkedText() else { return }
      let source = textView.string
      let selectedRanges = textView.selectedRanges
      let visibleOrigin = textView.enclosingScrollView?.contentView.bounds.origin
      let attributedText: NSAttributedString =
        switch format {
        case .json:
          JSONSyntaxHighlighter.highlight(source)
        case .form, .text:
          NSAttributedString(
            string: source,
            attributes: [
              .font: NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
              .foregroundColor: NSColor.labelColor,
            ],
          )
        }

      isApplyingAttributes = true
      textStorage.beginEditing()
      textStorage.setAttributedString(attributedText)
      textStorage.endEditing()
      if preservingSelection {
        textView.selectedRanges = selectedRanges
      }
      if let visibleOrigin {
        textView.enclosingScrollView?.contentView.scroll(to: visibleOrigin)
      }
      textView.typingAttributes = [
        .font: NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        .foregroundColor: NSColor.labelColor,
      ]
      isApplyingAttributes = false
      VariableHighlight.apply(variables, to: textView)
      renderedText = source
      renderedFormat = format
      renderedColorScheme = colorScheme
      rulerView?.needsDisplay = true
    }
  }
}

final class CodeNSTextView: NSTextView {
  var completion: VariableCompletionController?
  var hover: VariableHover?
  private var hoverArea: NSTrackingArea?

  var peerCarets: [Int] = [] {
    didSet {
      if oldValue != peerCarets {
        needsDisplay = true
      }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard !peerCarets.isEmpty, !hasMarkedText(), let window else { return }
    NSColor.controlAccentColor.setFill()
    for offset in peerCarets where (0 ... string.utf16.count).contains(offset) {
      let range = NSRange(location: offset, length: 0)
      guard Range(range, in: string) != nil else { continue }
      let screen = firstRect(forCharacterRange: range, actualRange: nil)
      guard screen.height > 0 else { continue }
      let rect = convert(window.convertFromScreen(screen), from: nil)
      NSRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height).fill()
      NSRect(x: rect.minX, y: rect.minY, width: 6, height: 3).fill()
    }
  }

  private static func listCommand(for event: NSEvent) -> Selector? {
    guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return nil }
    return switch event.keyCode {
    case 48: #selector(NSResponder.insertTab(_:))
    case 36, 76: #selector(NSResponder.insertNewline(_:))
    case 53: #selector(NSResponder.cancelOperation(_:))
    case 125: #selector(NSResponder.moveDown(_:))
    case 126: #selector(NSResponder.moveUp(_:))
    default: nil
    }
  }

  override func resignFirstResponder() -> Bool {
    (delegate as? CodeTextEditor.Coordinator)?.onCaret?(nil, false)
    completion?.dismiss()
    hover?.pointerExited()
    return super.resignFirstResponder()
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
    hover?.pointerMoved(to: convert(event.locationInWindow, from: nil), in: self)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    hover?.pointerExited()
  }

  override func paste(_ sender: Any?) {
    if
      let pasted = NSPasteboard.general.string(forType: .string),
      let formatted = JSONBodyText.pasteReplacement(existing: string, pasted: pasted) {
      insertText(formatted, replacementRange: NSRange(location: 0, length: (string as NSString).length))
      return
    }
    super.paste(sender)
  }

  override func keyDown(with event: NSEvent) {
    // AppKit: Return accepts text that is being composed (Korean, Japanese).
    if hasMarkedText() {
      super.keyDown(with: event)
      return
    }
    if let completion, completion.isShowing, let command = Self.listCommand(for: event), completion.handle(command) {
      return
    }
    guard !event.modifierFlags.contains(.command), let characters = event.characters, characters.count == 1 else {
      super.keyDown(with: event)
      return
    }

    let char = characters
    let range = selectedRange()

    switch event.keyCode {
    case 48 where isEditable && event.modifierFlags.isDisjoint(with: [.command, .control, .option]):
      if !event.modifierFlags.contains(.shift) {
        applyAsOneStep(CodeEditorLogic.tabAction(in: string, selectedRange: range))
        scrollToCaret()
      } else if let action = CodeEditorLogic.backtabAction(in: string, selectedRange: range) {
        applyAsOneStep(action)
        scrollToCaret()
      }

    case 36:
      apply(CodeEditorLogic.newlineAction(in: string, selectedRange: range))
      scrollToCaret()

    case 51:
      if let action = CodeEditorLogic.backspacePairAction(in: string, selectedRange: range) {
        apply(action)
        scrollToCaret()
      } else {
        super.keyDown(with: event)
      }

    default:
      let isClosing = CodeEditorLogic.closingBrackets.contains(char) || char == "\"" || char == "'"
      if isClosing, let position = CodeEditorLogic.skipPosition(char: char, in: string, selectedRange: range) {
        setSelectedRange(NSRange(location: position, length: 0))
        scrollToCaret()
        return
      }

      if let action = CodeEditorLogic.pairInsertAction(char: char, in: string, selectedRange: range) {
        apply(action)
        scrollToCaret()
      } else {
        super.keyDown(with: event)
      }
    }
  }

  private func scrollToCaret() {
    guard isEditable, selectedRange().length == 0 else { return }
    scrollRangeToVisible(selectedRange())
  }

  private func apply(_ action: CodeEditorAction) {
    guard shouldChangeText(in: action.replaceRange, replacementString: action.replacement) else { return }
    replaceCharacters(in: action.replaceRange, with: action.replacement)
    setSelectedRange(action.selectedRange)
    didChangeText()
  }

  private func applyAsOneStep(_ action: CodeEditorAction) {
    guard isEditable else { return }
    breakUndoCoalescing()
    registerUndo(selecting: selectedRange())
    apply(action)
    registerUndo(selecting: action.selectedRange)
    breakUndoCoalescing()
  }

  private func registerUndo(selecting range: NSRange) {
    guard let textStorage else { return }
    undoManager?.registerUndo(withTarget: textStorage) { [weak self] _ in
      self?.registerUndo(selecting: range)
      self?.setSelectedRange(range)
      self?.scrollRangeToVisible(range)
    }
  }

  func forgetUndo() {
    guard let textStorage else { return }
    breakUndoCoalescing()
    undoManager?.removeAllActions(withTarget: textStorage)
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if window != nil, newWindow !== window {
      forgetUndo()
    }
    super.viewWillMove(toWindow: newWindow)
  }

  func rewrite(as json: String, actionName: String) {
    if hasMarkedText() {
      unmarkText()
      inputContext?.discardMarkedText()
    }
    let old = string
    guard isEditable, json != old else { return }
    let selection = selectedRange()
    let lower = JSONBodyText.offset(selection.location, of: old, in: json)
    let upper = selection.length == 0 ? lower : JSONBodyText.offset(NSMaxRange(selection), of: old, in: json)
    let isInView = isInView(NSMaxRange(selection))
    applyAsOneStep(CodeEditorAction(
      replaceRange: NSRange(location: 0, length: old.utf16.count),
      replacement: json,
      cursorPosition: lower,
      selectionLength: max(0, upper - lower),
    ))
    undoManager?.setActionName(actionName)
    if isInView {
      scrollRangeToVisible(NSRange(location: upper, length: 0))
    }
  }

  override func scrollRangeToVisible(_ range: NSRange) {
    super.scrollRangeToVisible(range)
    if
      window?.firstResponder === self, NSMaxRange(range) == NSMaxRange(selectedRange()),
      let row = caretRow {
      showInPage(row)
    }
  }

  func showInPage(_ row: NSRect) {
    guard
      let scrollView = enclosingScrollView,
      (delegate as? CodeTextEditor.Coordinator)?.onContentHeightChange == nil
    else { return }
    let shown = row.intersection(scrollView.documentVisibleRect)
    guard !shown.isEmpty else { return }
    scrollView.scrollToVisible(convert(shown, to: scrollView))
  }

  var caretRow: NSRect? {
    guard let layoutManager, let length = textStorage?.length else { return nil }
    let caret = NSMaxRange(selectedRange())
    var row = caret == length ? layoutManager.extraLineFragmentRect : .zero
    if row.height == 0, length > 0 {
      let glyph = layoutManager.glyphIndexForCharacter(at: min(caret, length - 1))
      row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    }
    return row.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
  }

  func caretRow(above y: CGFloat) -> NSRect? {
    guard let layoutManager, let textContainer, let length = textStorage?.length else { return nil }
    let height = max(0, y - textContainerOrigin.y)
    layoutManager.ensureLayout(
      forBoundingRect: NSRect(x: 0, y: 0, width: textContainer.size.width, height: height),
      in: textContainer,
    )
    let last = min(NSMaxRange(selectedRange()), length - 1)
    guard last < layoutManager.firstUnlaidCharacterIndex(), let row = caretRow, row.maxY < y else { return nil }
    return row
  }

  private func isInView(_ location: Int) -> Bool {
    guard let layoutManager, let textContainer else { return false }
    let origin = textContainerOrigin
    let glyphs = layoutManager.glyphRange(
      forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y),
      in: textContainer,
    )
    let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    return (characters.location ... NSMaxRange(characters)).contains(location)
  }
}

@MainActor
final class CodeTextEditorController {
  fileprivate(set) weak var textView: CodeNSTextView?

  func rewrite(as json: String, actionName: String) -> Bool {
    guard let textView else { return false }
    textView.rewrite(as: json, actionName: actionName)
    return true
  }
}

nonisolated struct CodeLineStarts {
  let starts: [Int]

  init(_ text: NSString) {
    var starts = [0]
    var location = 0
    while location < text.length {
      var end = 0
      var contentsEnd = 0
      text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
      if contentsEnd < end {
        starts.append(end)
      }
      location = end
    }
    self.starts = starts
  }

  func lineIndex(at location: Int) -> Int {
    var low = 0
    var high = starts.count - 1
    while low < high {
      let middle = (low + high + 1) / 2
      if starts[middle] <= location {
        low = middle
      } else {
        high = middle - 1
      }
    }
    return low
  }
}

final class CodeLineNumberRulerView: NSRulerView {
  struct LineLabel {
    let number: Int
    let row: NSRect
  }

  static let minimumThickness: CGFloat = 42
  private static let trailingPadding: CGFloat = 8
  private static let leadingPadding: CGFloat = 1
  private static let labelAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
    .foregroundColor: NSColor.tertiaryLabelColor,
  ]

  static func thickness(forLineCount lineCount: Int) -> CGFloat {
    let widest = String(repeating: "8", count: String(max(lineCount, 1)).count) as NSString
    let width = widest.size(withAttributes: labelAttributes).width
    return max(minimumThickness, (leadingPadding + width + trailingPadding).rounded(.up))
  }

  weak var textView: NSTextView? {
    didSet {
      NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: nil)
      lineStarts = nil
      guard let storage = textView?.textStorage else { return }
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(storageCharactersMayHaveChanged(_:)),
        name: NSTextStorage.didProcessEditingNotification,
        object: storage,
      )
    }
  }

  private var lineStarts: CodeLineStarts?
  private(set) var lineStartsBuildCount = 0

  @objc
  private func storageCharactersMayHaveChanged(_ notification: Notification) {
    guard let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else {
      return
    }
    lineStarts = nil
  }

  func visibleLineLabels() -> [LineLabel] {
    guard
      let textView,
      let layoutManager = textView.layoutManager,
      let textContainer = textView.textContainer,
      let storage = textView.textStorage
    else { return [] }

    let text: NSString = storage.mutableString
    let lines: CodeLineStarts
    if let lineStarts {
      lines = lineStarts
    } else {
      lines = CodeLineStarts(text)
      lineStarts = lines
      lineStartsBuildCount += 1
    }

    let visibleRect = textView.visibleRect
    let origin = textView.textContainerOrigin
    let glyphRange = layoutManager.glyphRange(
      forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y),
      in: textContainer,
    )
    let characterRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

    func label(forLineAt index: Int) -> LineLabel? {
      let start = lines.starts[index]
      var fragment: NSRect
      if start < text.length {
        fragment = layoutManager.lineFragmentRect(
          forGlyphAt: layoutManager.glyphIndexForCharacter(at: start),
          effectiveRange: nil,
        )
      } else {
        fragment = layoutManager.extraLineFragmentRect
        if fragment.height == 0, text.length == 0 {
          fragment = NSRect(x: 0, y: 0, width: 0, height: 16)
        }
      }
      let row = fragment.offsetBy(dx: origin.x, dy: origin.y)
      guard row.height > 0, row.maxY > visibleRect.minY, row.minY < visibleRect.maxY else { return nil }
      return LineLabel(number: index + 1, row: row)
    }

    var labels = [LineLabel]()
    var index = lines.lineIndex(at: characterRange.location)
    while index < lines.starts.count, lines.starts[index] <= NSMaxRange(characterRange) {
      if let label = label(forLineAt: index) {
        labels.append(label)
      }
      index += 1
    }
    let lastIndex = lines.starts.count - 1
    if
      text.length > 0, lines.starts[lastIndex] == text.length, labels.last?.number != lastIndex + 1,
      let label = label(forLineAt: lastIndex) {
      labels.append(label)
    }
    return labels
  }

  override func draw(_: NSRect) {
    guard let textView, textView.enclosingScrollView != nil else { return }

    for lineLabel in visibleLineLabels() {
      let y = convert(lineLabel.row, from: textView).minY
      let label = "\(lineLabel.number)" as NSString
      let labelSize = label.size(withAttributes: Self.labelAttributes)
      label.draw(
        at: NSPoint(x: ruleThickness - labelSize.width - Self.trailingPadding, y: y + 1),
        withAttributes: Self.labelAttributes,
      )
    }

    if let lineCount = lineStarts?.starts.count {
      let needed = Self.thickness(forLineCount: lineCount)
      if abs(needed - ruleThickness) >= 0.5 {
        DispatchQueue.main.async { [weak self] in
          self?.ruleThickness = needed
        }
      }
    }
  }
}

public nonisolated enum CodeEditorFormat: String, CaseIterable, Identifiable, Sendable {
  case json = "JSON"
  case form = "Form"
  case text = "Text"

  public static func detect(body: String, contentType: String?) -> Self {
    let contentType = contentType?.lowercased() ?? ""
    if contentType.contains("json") || JSONBodyText.looksLikeJSON(body) {
      return .json
    }
    return contentType.contains("x-www-form-urlencoded") ? .form : .text
  }

  public var contentType: String? {
    switch self {
    case .json: "application/json"
    case .form: "application/x-www-form-urlencoded"
    case .text: nil
    }
  }

  public var id: String {
    rawValue
  }
}
