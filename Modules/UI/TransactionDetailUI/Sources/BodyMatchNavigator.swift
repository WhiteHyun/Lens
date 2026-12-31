import AppKit
import Observation

@MainActor
@Observable
final class BodyMatchNavigator {
  static let inlineLength = 100_000
  nonisolated static let revealLength = 500_000

  enum FirstMatch {
    case reveal
    case onShow
    case stay
  }

  private(set) var count = 0
  private(set) var isTruncated = false
  private(set) var current: Int?

  @ObservationIgnored private var terms: [BodySearchTerm] = []
  @ObservationIgnored private var searchStart = 0
  @ObservationIgnored private weak var textView: NSTextView?
  @ObservationIgnored private var ranges: [NSRange] = []
  @ObservationIgnored private var markedText: String?
  @ObservationIgnored private var search: Task<Void, Never>?
  @ObservationIgnored private var firstMatch: FirstMatch? = .reveal

  func setTerms(_ terms: [BodySearchTerm], startingAt start: Int) {
    guard terms != self.terms || start != searchStart else { return }
    self.terms = terms
    searchStart = start
    firstMatch = .reveal
    refresh()
  }

  func attach(_ textView: NSTextView) {
    guard self.textView !== textView else { return }
    self.textView = textView
    firstMatch = .reveal
    refresh()
  }

  func open(
    _ terms: [BodySearchTerm],
    startingAt start: Int,
    in textView: NSTextView,
    matches: BodySearchMatches?,
    firstMatch: FirstMatch,
  ) {
    self.textView = textView
    self.terms = terms
    searchStart = start
    self.firstMatch = firstMatch
    if current != nil {
      current = nil
    }
    guard let matches else {
      refresh()
      return
    }
    search?.cancel()
    search = nil
    let isKept = (textView.textStorage?.length ?? 0) <= Self.inlineLength
    apply(matches, to: textView, text: isKept ? textView.string : nil)
  }

  func detach(_ textView: NSTextView) {
    guard self.textView === textView else { return }
    search?.cancel()
    search = nil
    self.textView = nil
    show(BodySearchMatches(), current: nil)
  }

  func textDidChange(in textView: NSTextView) {
    guard self.textView === textView else { return }
    refresh()
  }

  func showNext() {
    focusBody()
    step(by: 1)
  }

  func showPrevious() {
    focusBody()
    step(by: -1)
  }

  private func focusBody() {
    guard let textView, let window = textView.window, window.firstResponder !== textView else { return }
    window.makeFirstResponder(textView)
  }

  func canPerform(_ action: NSTextFinder.Action, in textView: NSTextView) -> Bool {
    guard
      self.textView === textView,
      !ranges.isEmpty,
      textView.enclosingScrollView?.isFindBarVisible != true
    else { return false }
    return action == .nextMatch || action == .previousMatch
  }

  @discardableResult
  func perform(_ action: NSTextFinder.Action, in textView: NSTextView) -> Bool {
    guard canPerform(action, in: textView) else { return false }
    step(by: action == .nextMatch ? 1 : -1)
    return true
  }

  private func refresh() {
    search?.cancel()
    search = nil
    guard let textView, !terms.isEmpty else {
      clearMarks()
      show(BodySearchMatches(), current: nil)
      return
    }
    let text = textView.string
    let terms = terms
    let start = searchStart
    let length = textView.textStorage?.length ?? 0
    let comparedText = length <= Self.inlineLength ? text : nil
    if length <= Self.inlineLength, !terms.contains(where: { $0.kind == .regex }) {
      apply(BodySearchMatcher.matches(of: terms, in: text, from: start), to: textView, text: comparedText)
      return
    }
    search = Task { [weak self, weak textView] in
      let matches = await BodySearchMatcher.search(terms, in: text, from: start)
      guard !Task.isCancelled, let self, let textView, self.textView === textView else { return }
      search = nil
      apply(matches, to: textView, text: comparedText)
    }
  }

  private func apply(_ matches: BodySearchMatches, to textView: NSTextView, text: String?) {
    let marker = BodyMatchMarker(textView: textView)
    marker.clear()
    guard !matches.ranges.isEmpty else {
      show(matches, current: nil)
      return
    }
    let reveals = firstMatch == .reveal
    let current: Int? =
      switch firstMatch {
      case .reveal, .onShow: 0
      case .stay: nil
      case nil: followedIndex(among: matches.ranges, in: text)
      }
    firstMatch = nil
    show(matches, current: current, text: text)
    for (index, range) in matches.ranges.enumerated() {
      marker.mark(range, isCurrent: index == current)
    }
    if reveals, Self.revealsAtOnce(matches.ranges[0], in: textView) {
      let first = matches.ranges[0]
      DispatchQueue.main.async { [weak self, weak textView] in
        guard let self, let textView, self.textView === textView, ranges.first == first else { return }
        textView.scrollRangeToVisible(first)
      }
    }
  }

  private func followedIndex(among new: [NSRange], in text: String?) -> Int? {
    guard let current else { return nil }
    let sameIndex = min(current, new.count - 1)
    guard ranges.indices.contains(current), let markedText, let text else { return sameIndex }
    let old = Self.utf16Units(of: markedText)
    let now = Self.utf16Units(of: text)
    let shared = min(old.count, now.count)
    var prefix = 0
    while prefix < shared, old[prefix] == now[prefix] {
      prefix += 1
    }
    var suffix = 0
    while suffix < shared - prefix, old[old.count - 1 - suffix] == now[now.count - 1 - suffix] {
      suffix += 1
    }
    let range = ranges[current]
    let location: Int
    if NSMaxRange(range) <= prefix {
      location = range.location
    } else if range.location >= old.count - suffix {
      location = range.location + now.count - old.count
    } else {
      return sameIndex
    }
    return new.firstIndex { $0.location == location } ?? sameIndex
  }

  private static func utf16Units(of text: String) -> [unichar] {
    let string = text as NSString
    var units = [unichar](repeating: 0, count: string.length)
    string.getCharacters(&units, range: NSRange(location: 0, length: string.length))
    return units
  }

  private func show(_ matches: BodySearchMatches, current: Int?, text: String? = nil) {
    ranges = matches.ranges
    markedText = text
    if count != matches.ranges.count {
      count = matches.ranges.count
    }
    if isTruncated != matches.isTruncated {
      isTruncated = matches.isTruncated
    }
    if self.current != current {
      self.current = current
    }
  }

  static func revealsAtOnce(_ first: NSRange, in textView: NSTextView) -> Bool {
    textView.textLayoutManager != nil || first.location <= revealLength
  }

  private func clearMarks() {
    guard let textView, !ranges.isEmpty else { return }
    BodyMatchMarker(textView: textView).clear()
  }

  private func step(by offset: Int) {
    guard let textView, !ranges.isEmpty, search == nil, (textView as? BaseBodyTextView)?.isHeld != true else { return }
    let previous = current
    let next = BodyMatchStep.index(after: previous, by: offset, count: ranges.count)
    current = next
    let marker = BodyMatchMarker(textView: textView)
    if let previous, previous != next, ranges.indices.contains(previous) {
      marker.mark(ranges[previous], isCurrent: false)
    }
    marker.mark(ranges[next], isCurrent: true)
    textView.scrollRangeToVisible(ranges[next])
    textView.showFindIndicator(for: ranges[next])
  }
}

nonisolated enum BodyMatchStep {
  static func index(after current: Int?, by offset: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    guard let current else { return offset < 0 ? count - 1 : 0 }
    return ((current + offset) % count + count) % count
  }
}

// TextKit: reading `layoutManager` turns a TextKit 2 view into TextKit 1 for good.
@MainActor
struct BodyMatchMarker {
  let textView: NSTextView

  private static var currentBackground: NSColor {
    .findHighlightColor
  }

  private static var otherBackground: NSColor {
    NSColor.findHighlightColor.withAlphaComponent(0.4)
  }

  func clear() {
    if let layoutManager = textView.textLayoutManager {
      let all = layoutManager.documentRange
      layoutManager.removeRenderingAttribute(.backgroundColor, for: all)
      layoutManager.removeRenderingAttribute(.foregroundColor, for: all)
      textView.needsDisplay = true
    } else if let layoutManager = textView.layoutManager {
      let all = NSRange(location: 0, length: textView.textStorage?.length ?? 0)
      layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
      layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
    }
  }

  func mark(_ range: NSRange, isCurrent: Bool) {
    guard range.length > 0, NSMaxRange(range) <= textView.textStorage?.length ?? 0 else { return }
    let background = isCurrent ? Self.currentBackground : Self.otherBackground
    if let layoutManager = textView.textLayoutManager {
      guard
        let content = layoutManager.textContentManager,
        let start = content.location(content.documentRange.location, offsetBy: range.location),
        let end = content.location(start, offsetBy: range.length),
        let textRange = NSTextRange(location: start, end: end)
      else { return }
      layoutManager.addRenderingAttribute(.backgroundColor, value: background, for: textRange)
      if isCurrent {
        layoutManager.addRenderingAttribute(.foregroundColor, value: NSColor.black, for: textRange)
      } else {
        layoutManager.removeRenderingAttribute(.foregroundColor, for: textRange)
      }
      textView.needsDisplay = true
    } else if let layoutManager = textView.layoutManager {
      layoutManager.addTemporaryAttribute(.backgroundColor, value: background, forCharacterRange: range)
      if isCurrent {
        layoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.black, forCharacterRange: range)
      } else {
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
      }
    }
  }
}

class BaseBodyTextView: NSTextView {
  weak var matchNavigator: BodyMatchNavigator?
  var menuItems: ((_ characterIndex: Int) -> [NSMenuItem])?

  var isHeld = false {
    didSet {
      guard isHeld, !oldValue else { return }
      super.setSelectedRanges(
        [NSValue(range: NSRange(location: 0, length: 0))],
        affinity: .downstream,
        stillSelecting: false,
      )
    }
  }

  private var windowAction: (() -> Void)?

  func whenInWindow(_ action: @escaping () -> Void) {
    if window == nil {
      windowAction = action
    } else {
      action()
    }
  }

  override func setFrameSize(_ newSize: NSSize) {
    guard let scrollView = enclosingScrollView else { return super.setFrameSize(newSize) }
    let clip = scrollView.contentView
    let y = clip.bounds.minY
    super.setFrameSize(newSize)
    let top = -clip.contentInsets.top
    if y <= top, clip.bounds.minY > top {
      scrollView.scrollDocument(to: top)
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, let action = windowAction else { return }
    windowAction = nil
    action()
  }

  override func setSelectedRanges(
    _ ranges: [NSValue],
    affinity: NSSelectionAffinity,
    stillSelecting stillSelectingFlag: Bool,
  ) {
    guard !isHeld else { return }
    super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
  }

  override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
    guard !isHeld else { return false }
    return super.writeSelection(to: pboard, types: types)
  }

  override func validRequestor(
    forSendType sendType: NSPasteboard.PasteboardType?,
    returnType: NSPasteboard.PasteboardType?,
  ) -> Any? {
    guard !isHeld else { return nil }
    return super.validRequestor(forSendType: sendType, returnType: returnType)
  }

  override func scrollRangeToVisible(_ range: NSRange) {
    guard !isHeld else { return }
    super.scrollRangeToVisible(range)
  }

  override func showFindIndicator(for charRange: NSRange) {
    guard !isHeld else { return }
    super.showFindIndicator(for: charRange)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard !isHeld else { return nil }
    let menu = super.menu(for: event)
    guard let menu, let menuItems else { return menu }
    let items = menuItems(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
    guard !items.isEmpty else { return menu }
    for (offset, item) in items.enumerated() {
      menu.insertItem(item, at: offset)
    }
    menu.insertItem(.separator(), at: items.count)
    return menu
  }

  func findBarWillOpen() {
  }

  override func performTextFinderAction(_ sender: Any?) {
    guard !isHeld else { return }
    let action = Self.finderAction(of: sender)
    if let action, matchNavigator?.perform(action, in: self) == true {
      return
    }
    if action == .showFindInterface {
      findBarWillOpen()
    }
    super.performTextFinderAction(sender)
  }

  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    guard !isHeld else { return false }
    if
      item.action == #selector(performTextFinderAction(_:)),
      let action = NSTextFinder.Action(rawValue: item.tag),
      matchNavigator?.canPerform(action, in: self) == true {
      return true
    }
    return super.validateUserInterfaceItem(item)
  }

  private static func finderAction(of sender: Any?) -> NSTextFinder.Action? {
    (sender as? any NSValidatedUserInterfaceItem).flatMap { NSTextFinder.Action(rawValue: $0.tag) }
  }
}
