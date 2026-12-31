import AppKit
import DesignTokens
import DockUI
import LensFoundation
import SwiftUI
import SyntaxHighlightUI

struct JSONBodyView: NSViewRepresentable {
  enum Document {
    case text(String)
    case prepared(PreparedContent)

    var source: String {
      switch self {
      case let .text(text): text
      case let .prepared(content): content.source
      }
    }

    fileprivate var prepared: PreparedContent {
      switch self {
      case let .text(text): PreparedContent(prettyJSON: text)
      case let .prepared(content): content
      }
    }
  }

  let document: Document
  var findController: TextViewerFindController?
  var matchNavigator: BodyMatchNavigator?
  var variableMenu: JSONVariableMenu?
  var showing: BodyShowing?

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isPaneResizing) private var isPaneResizing

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let textContainer = NSTextContainer(
      size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    )
    textContainer.widthTracksTextView = true
    textContainer.lineFragmentPadding = 4

    let layoutManager = NSLayoutManager()
    layoutManager.addTextContainer(textContainer)

    let textStorage = NSTextStorage()
    textStorage.addLayoutManager(layoutManager)

    let textView = JSONTextView(frame: .zero, textContainer: textContainer)
    textView.coordinator = context.coordinator
    textView.branchPress.textView = textView
    TextViewerConfiguration.configure(textView, findController: findController)
    textView.isRichText = true
    textView.isHorizontallyResizable = false
    textView.isVerticallyResizable = true
    textView.autoresizingMask = [.width, .height]
    textView.textContainerInset = NSSize(width: 0, height: 6)
    textView.font = NSFont.monospacedSystemFont(
      ofSize: NSFont.systemFontSize,
      weight: .regular,
    )
    textView.minSize = NSSize(width: 0, height: 0)
    textView.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude,
    )

    let scrollView = BodyScrollView()
    scrollView.documentView = textView
    scrollView.addSubview(textView.branchPress)
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = false
    scrollView.autohidesScrollers = true
    scrollView.didLayOut = { [weak coordinator = context.coordinator] in
      coordinator?.didLayOut()
    }
    scrollView.borderType = .noBorder

    let ruler = JSONBodyRulerView(scrollView: scrollView, orientation: .verticalRuler)
    ruler.clientView = textView
    ruler.coordinator = context.coordinator
    ruler.ruleThickness = 44
    ruler.wantsLayer = true
    scrollView.verticalRulerView = ruler
    scrollView.hasVerticalRuler = true
    scrollView.rulersVisible = true

    NotificationCenter.default.addObserver(
      context.coordinator,
      selector: #selector(Coordinator.boundsDidChange(_:)),
      name: NSView.boundsDidChangeNotification,
      object: scrollView.contentView,
    )
    scrollView.contentView.postsBoundsChangedNotifications = true

    context.coordinator.scrollView = scrollView
    context.coordinator.textView = textView
    context.coordinator.rulerView = ruler
    context.coordinator.connect(findController, matchNavigator, to: textView)
    textView.menuItems = { [weak coordinator = context.coordinator] index in
      coordinator?.menuItems(atCharacter: index) ?? []
    }

    return scrollView
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    let coordinator = context.coordinator
    coordinator.variableMenu = variableMenu
    if let textView = nsView.documentView as? NSTextView {
      coordinator.connect(findController, matchNavigator, to: textView)
    }
    coordinator.setPaneResizing(isPaneResizing)
    if let showing {
      coordinator.show(document, as: showing, in: colorScheme)
      return
    }
    if coordinator.prepared?.source != document.source {
      coordinator.foldedLines = []
      coordinator.lastColorScheme = colorScheme
      coordinator.setContent(document.prepared)
    } else {
      coordinator.colorSchemeMayHaveChanged(to: colorScheme)
    }
  }

  static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
    if let textView = nsView.documentView as? NSTextView {
      coordinator.disconnect(from: textView)
    }
    NotificationCenter.default.removeObserver(coordinator)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    nsView _: NSScrollView,
    context _: Context,
  ) -> CGSize? {
    NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
  }
}

extension JSONBodyView {
  final class Coordinator: BaseBodyViewerCoordinator {
    weak var rulerView: JSONBodyRulerView?

    var prepared: PreparedContent?
    var foldedLines: Set<Int> = []
    var lastColorScheme: ColorScheme?
    var displayedToOriginal: [Int] = []
    var displayedLineStartLocations: [Int] = []
    var variableMenu: JSONVariableMenu?
    private var lineLocations: (source: String, locations: [JSONLocation?])?

    func menuItems(atCharacter index: Int) -> [NSMenuItem] {
      let copies = copies(atCharacter: index).map(\.menuItem)
      let others = variableItems(atCharacter: index)
      return copies + (others.isEmpty ? [] : [.separator()] + others)
    }

    private func variableItems(atCharacter index: Int) -> [NSMenuItem] {
      guard let variableMenu, let location = location(ofCharacter: index) else { return [] }
      var items = [NSMenuItem]()
      if let save = variableMenu.save, let selection = variableMenu.selection(at: location) {
        items.append(MenuAction.item(title: String(localized: "Save as Variable…"), systemImage: "curlybraces") {
          save(selection)
        })
      }
      if let field = variableMenu.field, variableMenu.kind == .responseJSON {
        items.append(MenuAction.item(title: String(localized: "Watch Value"), systemImage: "eye") {
          field.pick(location, false)
        })
        items.append(MenuAction.item(title: String(localized: "Add as Column"), systemImage: "tablecells") {
          field.pick(location, true)
        })
      }
      return items
    }

    func location(ofCharacter index: Int) -> JSONLocation? {
      guard let prepared, !displayedLineStartLocations.isEmpty else { return nil }
      guard
        let line = displayedLineStartLocations.lastIndex(where: { $0 <= index }),
        displayedToOriginal.indices.contains(line)
      else { return nil }
      if lineLocations?.source != prepared.source {
        lineLocations = (prepared.source, JSONLocation.lines(ofPrettyJSON: prepared.rawLines))
      }
      let original = displayedToOriginal[line]
      guard let locations = lineLocations?.locations, locations.indices.contains(original) else { return nil }
      return locations[original]
    }

    @objc
    func boundsDidChange(_: Notification) {
      rulerView?.needsDisplay = true
    }

    func show(_ document: Document, as next: BodyShowing, in colorScheme: ColorScheme) {
      let isNewPage = showing?.page != next.page
      if isNewPage, showing?.subject != next.subject || prepared?.source != document.source {
        lastColorScheme = colorScheme
        turn(to: next) { opening in
          foldedLines = opening.anchor.foldedLines
          prepared = document.prepared
          updateRulerThickness()
          rebuildDisplayed()
        }
        return
      }
      update(next)
      colorSchemeMayHaveChanged(to: colorScheme)
    }

    func colorSchemeMayHaveChanged(to colorScheme: ColorScheme) {
      guard lastColorScheme != colorScheme, let prepared else { return }
      lastColorScheme = colorScheme
      rehighlight(prettyJSON: prepared.source)
    }

    func textDidChange() {
      guard let textView else { return }
      matchNavigator?.textDidChange(in: textView)
    }

    func setContent(_ prepared: PreparedContent) {
      self.prepared = prepared
      updateRulerThickness()
      rebuildDisplayed()
      scroll(to: .top)
      textView?.setSelectedRange(NSRange(location: 0, length: 0))
      textDidChange()
    }

    func rehighlight(prettyJSON: String) {
      prepared = PreparedContent(prettyJSON: prettyJSON)
      rebuildDisplayed()
      textDidChange()
    }

    private func updateRulerThickness() {
      guard let ruler = rulerView, let prepared else { return }
      let sample = String(repeating: "0", count: prepared.maxLineDigits)
      let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
      let width = (sample as NSString).size(withAttributes: [.font: font]).width
      ruler.ruleThickness = max(width + 28, 44)
    }

    func rebuildDisplayed() {
      guard
        let prepared,
        let textView,
        let textStorage = textView.textStorage
      else { return }

      let (attributed, mapping, lineStarts) = Self.buildDisplayed(
        prepared: prepared,
        folded: foldedLines,
      )
      displayedToOriginal = mapping
      displayedLineStartLocations = lineStarts

      textStorage.replaceAll(with: attributed)

      rulerView?.needsDisplay = true
    }

    override var bodyText: BodyText? {
      prepared.map { BodyText($0.lines) }
    }

    override func currentAnchor() -> BodyAnchor {
      var anchor = BodyAnchor(foldedLines: foldedLines)
      guard
        let prepared, !displayedLineStartLocations.isEmpty,
        let layout = lineLayout, let clip = scrollView?.contentView
      else { return anchor }
      let edge = clip.bounds.minY - layout.inset
      anchor.distance = -edge
      let top = edge + clip.contentInsets.top
      guard top > 0 else { return anchor }
      let first = layout.manager.glyphIndex(for: NSPoint(x: 0, y: top), in: layout.container)
      var glyph = first
      while layout.manager.isValidGlyphIndex(glyph) {
        let row = layout.row(ofGlyph: glyph)
        guard row.rect.minY < edge + clip.bounds.height else { break }
        if let offset = originalOffset(ofDisplayed: row.characters.location, ifItHasAPlaceIn: prepared.lines) {
          anchor.offset = offset
          anchor.distance = row.rect.minY - edge
          return anchor
        }
        guard NSMaxRange(row.glyphs) > glyph else { break }
        glyph = NSMaxRange(row.glyphs)
      }
      var line = displayedLine(at: layout.manager.characterIndexForGlyph(at: first))
      while line > 0 {
        line -= 1
        let start = displayedLineStartLocations[line]
        if let offset = originalOffset(ofDisplayed: start, ifItHasAPlaceIn: prepared.lines) {
          anchor.offset = offset
          anchor.distance = layout.row(ofCharacter: start).rect.minY - edge
          return anchor
        }
      }
      return anchor
    }

    override func scroll(to anchor: BodyAnchor) {
      guard let layout = lineLayout, let scrollView else { return }
      let clip = scrollView.contentView
      var y = -clip.contentInsets.top
      if
        !anchor.isAtStart,
        let shown = displayedRange(of: NSRange(location: anchor.offset, length: 0)) {
        y = layout.row(ofCharacter: shown.location).rect.minY + layout.inset - anchor.distance
        layout.layOut(down: y + clip.bounds.height * 2)
      }
      scrollView.scrollDocument(to: y)
    }

    override func displayedRange(of range: NSRange) -> NSRange? {
      guard let prepared, let textView, !displayedToOriginal.isEmpty else { return nil }
      let line = prepared.lines.line(at: range.location)
      let index = TextViewerLineIndex.line(containingUTF16Location: line, lineStarts: displayedToOriginal) ?? 0
      guard displayedToOriginal[index] == line else { return nil }
      let next = index + 1
      let end = next < displayedLineStartLocations.count
        ? displayedLineStartLocations[next] - 1
        : textView.textStorage?.length ?? 0
      let start = min(displayedLineStartLocations[index] + range.location - prepared.lineStartLocations[line], end)
      return NSRange(location: start, length: min(range.length, end - start))
    }

    // TextKit: TextKit 1 knows a line's height only once everything above it is laid out.
    override func prepareToScroll(to range: NSRange) {
      guard let layout = lineLayout, let clip = scrollView?.contentView else { return }
      layout.layOut(down: layout.row(ofCharacter: range.location).rect.maxY + clip.bounds.height * 2)
    }

    var lineLayout: LineLayout? {
      guard let textView, let manager = textView.layoutManager, let container = textView.textContainer else { return nil }
      return LineLayout(manager: manager, container: container, inset: textView.textContainerInset.height)
    }

    func displayedLine(at character: Int) -> Int {
      TextViewerLineIndex.line(containingUTF16Location: character, lineStarts: displayedLineStartLocations) ?? 0
    }

    private func originalOffset(ofDisplayed character: Int, ifItHasAPlaceIn lines: JSONLines) -> Int? {
      let line = displayedLine(at: character)
      guard displayedToOriginal.indices.contains(line) else { return nil }
      let original = displayedToOriginal[line]
      guard lines.hasPlace(original) else { return nil }
      let column = min(character - displayedLineStartLocations[line], lines.rawLines[original].utf16.count)
      return lines.lineStartLocations[original] + column
    }

    static func buildDisplayed(
      prepared: PreparedContent,
      folded: Set<Int>,
    ) -> (NSAttributedString, [Int], [Int]) {
      if folded.isEmpty {
        return (prepared.fullHighlighted, Array(prepared.rawLines.indices), prepared.lineStartLocations)
      }

      let result = NSMutableAttributedString()
      var mapping = [Int]()
      var lineStarts = [Int]()
      let starts = prepared.lineStartLocations
      let source = prepared.fullHighlighted

      func appendLines(_ lines: Range<Int>) {
        guard !lines.isEmpty else { return }
        let start = starts[lines.lowerBound]
        let end = lines.upperBound < starts.count ? starts[lines.upperBound] : source.length
        let delta = result.length - start
        mapping.append(contentsOf: lines)
        for line in lines {
          lineStarts.append(starts[line] + delta)
        }
        result.append(source.attributedSubstring(from: NSRange(location: start, length: end - start)))
      }

      var nextLine = 0
      for line in folded.sorted() {
        guard line >= nextLine, let region = prepared.foldRegions[line] else { continue }
        appendLines(nextLine ..< line)
        mapping.append(line)
        lineStarts.append(result.length)
        result.append(makeCollapsedLine(prepared: prepared, region: region, at: line))
        nextLine = region.endLine + 1
        if nextLine < starts.count {
          result.append(source.attributedSubstring(from: NSRange(location: starts[nextLine] - 1, length: 1)))
        }
      }
      appendLines(nextLine ..< starts.count)
      return (result, mapping, lineStarts)
    }

    private static func makeCollapsedLine(
      prepared: PreparedContent,
      region: FoldRegion,
      at lineIndex: Int,
    ) -> NSAttributedString {
      let line = prepared.rawLines[lineIndex]
      let openChar: Character = region.bracketType == .object ? "{" : "["
      let closeBracket: Character = region.bracketType == .object ? "}" : "]"

      let prefixString: String =
        if let bracketIdx = line.lastIndex(of: openChar) {
          String(line[line.startIndex ..< bracketIdx])
        } else {
          line
        }

      let closingTrimmed = prepared.rawLines[region.endLine]
        .trimmingCharacters(in: .whitespaces)
      let trailing = closingTrimmed.hasSuffix(",") ? "," : ""

      let result = NSMutableAttributedString()
      result.append(prepared.fullHighlighted.attributedSubstring(from: NSRange(
        location: prepared.lineStartLocations[lineIndex],
        length: prefixString.utf16.count,
      )))
      let start = result.length

      let font = NSFont.monospacedSystemFont(
        ofSize: NSFont.systemFontSize,
        weight: .regular,
      )
      let punctuationColor = SyntaxRole.punctuation.nsColor
      let secondaryColor = NSColor.secondaryLabelColor

      result.append(NSAttributedString(
        string: String(openChar),
        attributes: [.font: font, .foregroundColor: punctuationColor],
      ))
      result.append(NSAttributedString(
        string: " ← \(region.childCount) → ",
        attributes: [.font: font, .foregroundColor: secondaryColor],
      ))
      result.append(NSAttributedString(
        string: "\(closeBracket)\(trailing)",
        attributes: [.font: font, .foregroundColor: punctuationColor],
      ))
      result.addAttributes(
        [.foldedLine: lineIndex, .cursor: NSCursor.pointingHand],
        range: NSRange(location: start, length: result.length - start - trailing.utf16.count),
      )

      return result
    }
  }
}

struct LineLayout {
  let manager: NSLayoutManager
  let container: NSTextContainer
  let inset: CGFloat

  func row(ofGlyph glyph: Int) -> (rect: NSRect, glyphs: NSRange, characters: NSRange) {
    var glyphs = NSRange()
    let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
    return (rect, glyphs, manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
  }

  func row(ofCharacter character: Int) -> (rect: NSRect, glyphs: NSRange, characters: NSRange) {
    let glyph = manager.glyphIndexForCharacter(at: character)
    let last = manager.isValidGlyphIndex(glyph) ? glyph : glyph - 1
    return last >= 0 ? row(ofGlyph: last) : (.zero, NSRange(), NSRange())
  }

  func layOut(down y: CGFloat) {
    manager.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: container.size.width, height: max(y, 1)), in: container)
  }
}

nonisolated struct JSONLines: Sendable {
  let source: String
  let rawLines: [String]
  let lineStartLocations: [Int]
  let foldRegions: [Int: FoldRegion]
  let maxLineDigits: Int

  init(prettyJSON: String) {
    source = prettyJSON
    let lines = prettyJSON.components(separatedBy: "\n")
    rawLines = lines
    foldRegions = Self.parseFoldRegions(from: lines)
    maxLineDigits = max(String(lines.count).count, 2)

    var offsets = [Int]()
    offsets.reserveCapacity(lines.count)
    var loc = 0
    for line in lines {
      offsets.append(loc)
      loc += line.utf16.count + 1
    }
    lineStartLocations = offsets
  }

  func line(at offset: Int) -> Int {
    TextViewerLineIndex.line(containingUTF16Location: offset, lineStarts: lineStartLocations) ?? 0
  }

  func hasPlace(_ number: Int) -> Bool {
    guard
      number > 0, rawLines.indices.contains(number),
      let first = rawLines[number].utf8.first(where: { $0 != UInt8(ascii: " ") })
    else { return false }
    return first != UInt8(ascii: "}") && first != UInt8(ascii: "]")
  }

  private static func parseFoldRegions(from lines: [String]) -> [Int: FoldRegion] {
    var regions = [Int: FoldRegion]()
    var stack = [(line: Int, type: FoldRegion.BracketType, children: Int)]()

    for (i, line) in lines.enumerated() {
      guard let first = line.first(where: { !$0.isWhitespace }) else { continue }
      if first == "}" || first == "]" {
        guard let start = stack.popLast(), i > start.line + 1 else { continue }
        regions[start.line] = FoldRegion(
          startLine: start.line,
          endLine: i,
          bracketType: start.type,
          childCount: start.children,
        )
        continue
      }

      if !stack.isEmpty {
        stack[stack.count - 1].children += 1
      }
      if line.last == "{" {
        stack.append((i, .object, 0))
      } else if line.last == "[" {
        stack.append((i, .array, 0))
      }
    }
    return regions
  }
}

nonisolated struct PreparedContent {
  let lines: JSONLines
  let fullHighlighted: NSAttributedString

  init(prettyJSON: String) {
    self.init(JSONLines(prettyJSON: prettyJSON))
  }

  init(_ lines: JSONLines) {
    self.lines = lines
    fullHighlighted = JSONSyntaxHighlighter.highlight(lines.source)
  }

  var source: String {
    lines.source
  }

  var rawLines: [String] {
    lines.rawLines
  }

  var lineStartLocations: [Int] {
    lines.lineStartLocations
  }

  var foldRegions: [Int: FoldRegion] {
    lines.foldRegions
  }

  var maxLineDigits: Int {
    lines.maxLineDigits
  }
}

nonisolated struct FoldRegion: Sendable {
  let startLine: Int
  let endLine: Int
  let bracketType: BracketType
  let childCount: Int

  enum BracketType: Sendable {
    case object
    case array
  }
}

final class JSONBodyRulerView: NSRulerView {
  weak var coordinator: JSONBodyView.Coordinator?
  private var pointer: NSPoint?
  private(set) var pointedLine: Int?

  override init(scrollView: NSScrollView?, orientation: NSRulerView.Orientation) {
    super.init(scrollView: scrollView, orientation: orientation)
    addTrackingArea(NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self,
    ))
  }

  @available(*, unavailable)
  required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool {
    true
  }

  override func draw(_ dirtyRect: NSRect) {
    drawHashMarksAndLabels(in: dirtyRect)
  }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    guard
      let coordinator, let prepared = coordinator.prepared, !coordinator.displayedToOriginal.isEmpty,
      let layout = coordinator.lineLayout,
      let scrollView
    else { return }
    pointedLine = pointer.flatMap(branchLine(under:))

    let rect = rect.intersection(bounds)
    let thickness = ruleThickness
    let offset = layout.inset - scrollView.contentView.bounds.minY
    let glyphRange = layout.manager.glyphRange(
      forBoundingRect: NSRect(
        x: 0,
        y: rect.minY - offset,
        width: scrollView.contentView.bounds.width,
        height: rect.height,
      ),
      in: layout.container,
    )

    var glyphIndex = glyphRange.location
    let glyphEnd = NSMaxRange(glyphRange)

    while glyphIndex < glyphEnd {
      let row = layout.row(ofGlyph: glyphIndex)
      let displayedLine = coordinator.displayedLine(at: row.characters.location)

      if coordinator.displayedLineStartLocations[displayedLine] == row.characters.location {
        let line = coordinator.displayedToOriginal[displayedLine]
        let y = row.rect.minY + offset + 1
        let color = line == pointedLine ? NSColor.labelColor : NSColor.tertiaryLabelColor
        draw("\(line + 1)", size: 11, in: color, endingAt: thickness - 20, y: y)
        if prepared.foldRegions[line] != nil {
          let isFolded = coordinator.foldedLines.contains(line)
          draw(isFolded ? "▸" : "▾", size: 10, in: color, endingAt: thickness - 6, y: y)
        }
      }

      glyphIndex = max(NSMaxRange(row.glyphs), glyphIndex + 1)
    }
  }

  private func draw(_ text: String, size: CGFloat, in color: NSColor, endingAt end: CGFloat, y: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
      .foregroundColor: color,
    ]
    let text = text as NSString
    let textSize = text.size(withAttributes: attributes)
    text.draw(
      in: NSRect(x: end - textSize.width, y: y, width: textSize.width, height: textSize.height),
      withAttributes: attributes,
    )
  }

  override func mouseEntered(with event: NSEvent) {
    movePointer(to: event.locationInWindow)
  }

  override func mouseMoved(with event: NSEvent) {
    movePointer(to: event.locationInWindow)
  }

  override func mouseExited(with _: NSEvent) {
    movePointer(to: nil)
  }

  private func movePointer(to point: NSPoint?) {
    pointer = point
    let line = point.flatMap(branchLine(under:))
    guard line != pointedLine else { return }
    for line in [pointedLine, line] {
      if let row = line.flatMap({ coordinator?.row(ofLine: $0) }), let clip = scrollView?.contentView {
        setNeedsDisplay(NSRect(x: 0, y: row.minY - clip.bounds.minY, width: bounds.width, height: row.height))
      }
    }
    pointedLine = line
  }

  private func branchLine(under point: NSPoint) -> Int? {
    let point = convert(point, from: nil)
    guard bounds.contains(point), let clip = scrollView?.contentView else { return nil }
    return coordinator?.branchLine(atHeight: point.y + clip.bounds.minY)
  }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    guard let line = branchLine(under: event.locationInWindow) else {
      super.mouseDown(with: event)
      return
    }
    coordinator?.toggleFold(at: line, withSiblings: event.modifierFlags.contains(.option))
  }
}
