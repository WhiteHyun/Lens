import AppKit
import LensFoundation

extension NSAttributedString.Key {
  static let foldedLine = NSAttributedString.Key("LensFoldedLine")
}

extension JSONBodyView.Coordinator {
  func toggleFold(at line: Int, withSiblings: Bool = false) {
    guard let prepared, prepared.foldRegions[line] != nil, showing?.isHeld != true else { return }
    let lines = withSiblings ? prepared.lines.siblings(ofFold: line) : [line]
    keepingPlace(ofLine: line) {
      if foldedLines.contains(line) {
        foldedLines.subtract(lines)
      } else {
        foldedLines.formUnion(lines)
      }
      rebuildDisplayed()
    }
    textDidChange()
  }

  func unfoldAll() {
    guard let prepared, !foldedLines.isEmpty, showing?.isHeld != true else { return }
    keepingPlace(ofLine: prepared.lines.line(at: currentAnchor().offset)) {
      foldedLines = []
      rebuildDisplayed()
    }
    textDidChange()
  }

  private func keepingPlace(ofLine line: Int, _ change: () -> Void) {
    guard let textView, let prepared, !displayedToOriginal.isEmpty else { return change() }
    let height = row(ofLine: line).map { $0.minY - (scrollView?.contentView.bounds.minY ?? 0) }
    let selection = textView.selectedRange()
    let start = originalOffset(ofDisplayed: selection.location, in: prepared)
    let end = originalOffset(ofDisplayed: NSMaxRange(selection), in: prepared)
    change()
    let from = displayedRange(of: NSRange(location: start, length: 0))
    let to = displayedRange(of: NSRange(location: end, length: 0))
    if let from, let to {
      textView.setSelectedRange(NSRange(location: from.location, length: max(to.location - from.location, 0)))
    } else if let fold = displayedRange(of: NSRange(location: prepared.lineStartLocations[line], length: 0)) {
      textView.setSelectedRange(fold)
    }
    if let height {
      scroll(to: BodyAnchor(offset: prepared.lineStartLocations[line], distance: height, foldedLines: foldedLines))
    }
  }

  private func originalOffset(ofDisplayed character: Int, in prepared: PreparedContent) -> Int {
    let displayed = displayedLine(at: character)
    let line = displayedToOriginal[displayed]
    let column = min(character - displayedLineStartLocations[displayed], prepared.rawLines[line].utf16.count)
    return prepared.lineStartLocations[line] + column
  }

  func foldedLine(at point: NSPoint) -> Int? {
    guard
      !foldedLines.isEmpty, showing?.isHeld != true,
      let textView, let storage = textView.textStorage, let layout = lineLayout
    else { return nil }
    let origin = textView.textContainerOrigin
    let point = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
    let glyph = layout.manager.glyphIndex(for: point, in: layout.container)
    guard
      layout.manager.isValidGlyphIndex(glyph),
      layout.manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: layout.container).contains(point)
    else { return nil }
    let character = layout.manager.characterIndexForGlyph(at: glyph)
    return storage.attribute(.foldedLine, at: character, effectiveRange: nil) as? Int
  }

  func branchLine(atHeight y: CGFloat) -> Int? {
    guard let prepared, showing?.isHeld != true, !displayedToOriginal.isEmpty, let layout = lineLayout else { return nil }
    let y = y - layout.inset
    let glyph = layout.manager.glyphIndex(for: NSPoint(x: 0, y: y), in: layout.container)
    guard layout.manager.isValidGlyphIndex(glyph) else { return nil }
    let row = layout.row(ofGlyph: glyph)
    guard (row.rect.minY ..< row.rect.maxY).contains(y) else { return nil }
    let line = displayedToOriginal[displayedLine(at: row.characters.location)]
    return prepared.foldRegions[line] == nil ? nil : line
  }

  func row(ofLine line: Int) -> NSRect? {
    guard
      let prepared, prepared.lineStartLocations.indices.contains(line), let layout = lineLayout,
      let start = displayedRange(of: NSRange(location: prepared.lineStartLocations[line], length: 0))
    else { return nil }
    return layout.row(ofCharacter: start.location).rect.offsetBy(dx: 0, dy: layout.inset)
  }

  func string(around index: Int) -> NSRange? {
    guard let storage = textView?.textStorage, !displayedLineStartLocations.isEmpty, index < storage.length else {
      return nil
    }
    let line = displayedLine(at: index)
    let start = displayedLineStartLocations[line]
    let end = line + 1 < displayedLineStartLocations.count ? displayedLineStartLocations[line + 1] - 1 : storage.length
    return JSONString.range(around: index, inLine: NSRange(location: start, length: end - start), of: storage.mutableString)
  }

  func copies(atCharacter index: Int) -> [JSONCopy] {
    guard let prepared, !displayedToOriginal.isEmpty else { return [] }
    let line = displayedToOriginal[displayedLine(at: index)]
    if line == 0 {
      return [JSONCopy(kind: .value, lines: prepared.lines, line: line)]
    }
    guard prepared.lines.hasPlace(line) else { return [] }
    return JSONCopy.Kind.allCases.map { JSONCopy(kind: $0, lines: prepared.lines, line: line) }
  }

  func accessibilityActions(atCharacter index: Int) -> [NSAccessibilityCustomAction] {
    guard let prepared, showing?.isHeld != true, !displayedToOriginal.isEmpty else { return [] }
    let line = displayedToOriginal[displayedLine(at: index)]
    var actions = [NSAccessibilityCustomAction]()
    func add(_ name: String, _ perform: @escaping @MainActor () -> Void) {
      actions.append(NSAccessibilityCustomAction(name: name) {
        MainActor.assumeIsolated(perform)
        return true
      })
    }
    if prepared.foldRegions[line] != nil {
      let isFolded = foldedLines.contains(line)
      let name = JSONLocation(ofLine: line, inPrettyJSON: prepared.rawLines)?.name ?? "JSON"
      add(isFolded ? String(localized: "Expand \(name)") : String(localized: "Collapse \(name)")) { [weak self] in
        self?.toggleFold(at: line)
      }
      if prepared.lines.siblings(ofFold: line).count > 1 {
        add(isFolded ? String(localized: "Expand All Siblings") : String(localized: "Collapse All Siblings")) { [weak self] in
          self?.toggleFold(at: line, withSiblings: true)
        }
      }
    }
    for copy in copies(atCharacter: index) {
      add(copy.title, copy.perform)
    }
    return actions
  }
}

struct JSONCopy {
  enum Kind: CaseIterable {
    case value
    case path
  }

  let kind: Kind
  let lines: JSONLines
  let line: Int

  var title: String {
    switch kind {
    case .value: String(localized: "Copy Value")
    case .path: String(localized: "Copy Path")
    }
  }

  var menuItem: NSMenuItem {
    MenuAction.item(title: title, systemImage: "doc.on.doc", perform: perform)
  }

  func perform() {
    let location = JSONLocation(ofLine: line, inPrettyJSON: lines.rawLines)
    switch kind {
    case .value:
      guard let value = lines.value(ofLine: line) else { return }
      TransactionCopyService.copyText(
        value,
        confirmation: location.map { String(localized: "Copied the value of “\($0.name)”") } ?? String(localized: "Copied JSON"),
      )

    case .path:
      guard let location else { return }
      TransactionCopyService.copyText(
        location.jqPath,
        confirmation: String(localized: "Copied the path of “\(location.name)”"),
      )
    }
  }
}
