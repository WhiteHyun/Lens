import AppKit
import DockUI
import SwiftUI

@MainActor
@Observable
final class TextViewerFindController {
  private(set) var hasSearched = false
  private(set) var searchedEndpoint: BodyEndpoint?

  @ObservationIgnored private weak var textView: NSTextView?
  @ObservationIgnored private var endpoint: BodyEndpoint?
  @ObservationIgnored private var rowsEndpoint: BodyEndpoint?
  @ObservationIgnored private var inheritance: Inheritance?

  private struct Inheritance {
    enum Focus {
      case text
      case findBar
      case elsewhere
    }

    let focus: Focus
    var hasFindBar: Bool

    static let fromRows: Inheritance = .init(focus: .findBar, hasFindBar: true)

    private init(focus: Focus, hasFindBar: Bool) {
      self.focus = focus
      self.hasFindBar = hasFindBar
    }

    init?(_ textView: NSTextView) {
      guard let scrollView = textView.enclosingScrollView else { return nil }
      hasFindBar = scrollView.isFindBarVisible
      let responder = scrollView.window?.firstResponder as? NSView
      if responder?.isDescendant(of: scrollView) != true {
        focus = .elsewhere
      } else if let bar = scrollView.findBarView, responder?.isDescendant(of: bar) == true {
        focus = .findBar
      } else {
        focus = .text
      }
    }
  }

  func attach(_ textView: NSTextView) {
    guard self.textView !== textView else { return }
    if let previous = self.textView {
      inheritance = Inheritance(previous)
    } else {
      inheritance = searchedEndpoint == nil ? nil : .fromRows
    }
    self.textView = textView
    setSearched(false)
  }

  func detach(_ textView: NSTextView) {
    guard self.textView === textView else { return }
    self.textView = nil
    setSearched(false)
    setSearchedEndpoint(nil)
  }

  func rowsDidChange(to endpoint: BodyEndpoint?) {
    rowsEndpoint = endpoint
    if endpoint != nil {
      setSearchedEndpoint(nil)
    }
  }

  func findBarDidChange(in textView: NSTextView) {
    guard self.textView === textView else { return }
    setSearchedEndpoint(isFindBarOpen ? endpoint : nil)
  }

  var hasKeyboard: Bool {
    textView.flatMap(Inheritance.init).map { $0.focus != .elsewhere } ?? false
  }

  func letGoOfKeyboard() {
    textView?.window?.makeFirstResponder(nil)
  }

  var isFindBarOpen: Bool {
    textView?.enclosingScrollView?.isFindBarVisible == true
  }

  @discardableResult
  func showFindInterface() -> Bool {
    if let rowsEndpoint {
      endpoint = rowsEndpoint
      setSearchedEndpoint(rowsEndpoint)
      return true
    }
    guard let textView, let window = textView.window, (textView as? BaseBodyTextView)?.isHeld != true else { return false }
    guard window.makeFirstResponder(textView) else { return false }
    openFindBar(of: textView)
    return true
  }

  func step(_ action: NSTextFinder.Action) {
    guard let textView else { return }
    perform(action, in: textView)
  }

  private func openFindBar(of textView: NSTextView) {
    perform(.showFindInterface, in: textView)
    setSearched(true)
  }

  private func perform(_ action: NSTextFinder.Action, in textView: NSTextView) {
    let sender = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
    sender.tag = action.rawValue
    textView.performTextFinderAction(sender)
  }

  private func setSearched(_ hasSearched: Bool) {
    if hasSearched != self.hasSearched {
      self.hasSearched = hasSearched
    }
  }

  private func setSearchedEndpoint(_ endpoint: BodyEndpoint?) {
    if endpoint != searchedEndpoint {
      searchedEndpoint = endpoint
    }
  }

  func bodyWillChange(to next: BodyEndpoint) -> Bool {
    let isSameEndpoint = endpoint == next
    endpoint = next
    guard var inheritance else {
      if !isSameEndpoint {
        closeFindBar()
      }
      return isFindBarOpen
    }
    self.inheritance = nil
    inheritance.hasFindBar = inheritance.hasFindBar && isSameEndpoint
    (textView as? BaseBodyTextView)?.whenInWindow { [weak self] in
      self?.takeOver(inheritance)
    }
    return inheritance.hasFindBar
  }

  private func takeOver(_ inheritance: Inheritance) {
    guard let textView, let window = textView.window else { return }
    defer { findBarDidChange(in: textView) }
    let responder = window.firstResponder
    let isTypingElsewhere = inheritance.focus == .elsewhere && (responder as? NSText)?.isFieldEditor == true
    let opensFindBar = inheritance.hasFindBar && !isTypingElsewhere
    if opensFindBar {
      openFindBar(of: textView)
    }
    switch inheritance.focus {
    case .findBar where opensFindBar:
      break
    case .text, .findBar:
      window.makeFirstResponder(textView)
    case .elsewhere:
      if opensFindBar {
        window.makeFirstResponder(responder)
      }
    }
  }

  private func closeFindBar() {
    setSearched(false)
    guard let textView, let scrollView = textView.enclosingScrollView, scrollView.isFindBarVisible else { return }
    if Inheritance(textView)?.focus == .findBar {
      textView.window?.makeFirstResponder(textView)
    }
    scrollView.isFindBarVisible = false
  }
}

nonisolated enum TextViewerLineIndex {
  static func line(containingUTF16Location location: Int, lineStarts: [Int]) -> Int? {
    guard !lineStarts.isEmpty else { return nil }

    let location = max(location, lineStarts[0])
    var lowerBound = 0
    var upperBound = lineStarts.count

    while lowerBound < upperBound {
      let middle = lowerBound + (upperBound - lowerBound) / 2
      if lineStarts[middle] <= location {
        lowerBound = middle + 1
      } else {
        upperBound = middle
      }
    }

    return max(0, lowerBound - 1)
  }
}

@MainActor
enum TextViewerConfiguration {
  static func configure(
    _ textView: NSTextView,
    findController: TextViewerFindController? = nil,
  ) {
    textView.wantsLayer = true
    textView.isEditable = false
    textView.isSelectable = true
    textView.drawsBackground = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    textView.usesFindBar = true
    textView.isIncrementalSearchingEnabled = true
    findController?.attach(textView)
  }

  static func makeScrollView(documentView: NSTextView) -> BodyScrollView {
    let scrollView = BodyScrollView()
    scrollView.documentView = documentView
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder
    return scrollView
  }
}

struct TextViewer: NSViewRepresentable {
  let text: String
  var findController: TextViewerFindController?
  var matchNavigator: BodyMatchNavigator?
  var showing: BodyShowing?
  @Environment(\.isPaneResizing) private var isPaneResizing

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSScrollView {
    let textView = BaseBodyTextView()
    TextViewerConfiguration.configure(textView, findController: findController)
    configureLayout(of: textView)

    let scrollView = TextViewerConfiguration.makeScrollView(documentView: textView)
    let coordinator = context.coordinator
    scrollView.didLayOut = { [weak coordinator] in
      coordinator?.didLayOut()
    }
    coordinator.scrollView = scrollView
    coordinator.textView = textView
    coordinator.connect(findController, matchNavigator, to: textView)
    show(in: textView, by: coordinator)
    return scrollView
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    guard let textView = nsView.documentView as? NSTextView else { return }
    context.coordinator.connect(findController, matchNavigator, to: textView)
    context.coordinator.setPaneResizing(isPaneResizing)
    show(in: textView, by: context.coordinator)
  }

  private func show(in textView: NSTextView, by coordinator: Coordinator) {
    if let showing {
      coordinator.show(text, as: showing, in: textView)
    } else {
      coordinator.update(text, in: textView)
    }
  }

  static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
    guard let textView = nsView.documentView as? NSTextView else { return }
    coordinator.disconnect(from: textView)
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

  private func configureLayout(of textView: NSTextView) {
    textView.textContainerInset = NSSize(width: 0, height: 4)
    textView.isHorizontallyResizable = false
    textView.isVerticallyResizable = true
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(
      width: 0,
      height: CGFloat.greatestFiniteMagnitude,
    )
    textView.minSize = .zero
    textView.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude,
    )
  }

  @MainActor
  final class Coordinator: BaseBodyViewerCoordinator {
    private var currentText: String?

    func update(_ text: String, in textView: NSTextView) {
      guard currentText != text else { return }
      defer { matchNavigator?.textDidChange(in: textView) }
      replace(with: text, in: textView)
      textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func replace(with text: String, in textView: NSTextView) {
      textView.isRichText = false
      textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
      textView.textColor = .labelColor
      textView.string = text
      currentText = text
    }

    func show(_ text: String, as next: BodyShowing, in textView: NSTextView) {
      guard showing?.page != next.page else {
        update(next)
        return
      }
      guard let showing, showing.subject == next.subject, showing.isRaw == next.isRaw, let current = currentText else {
        turn(to: next) { _ in
          replace(with: text, in: textView)
        }
        return
      }
      if let added = Self.addition(to: current, in: text) {
        update(next)
        guard !added.isEmpty else { return }
        append(added, to: textView)
        currentText = text
      } else {
        let place = BodyReadingPlace(currentAnchor(), in: BodyText(current))
        update(next)
        replace(with: text, in: textView)
        var opening = next.opening
        (opening.anchor, opening.match) = (place.anchor(in: BodyText(text)) ?? .top, nil)
        move(to: opening)
      }
      matchNavigator?.textDidChange(in: textView)
    }

    static func addition(to start: String, in text: String) -> String? {
      var start = start
      var text = text
      let length = start.withUTF8 { start in
        text.withUTF8 { text in
          guard start.count <= text.count else { return -1 }
          guard let first = start.baseAddress, let second = text.baseAddress else { return start.count }
          return memcmp(first, second, start.count) == 0 ? start.count : -1
        }
      }
      guard length >= 0 else { return nil }
      return String(text.utf8.dropFirst(length))
    }

    private func append(_ text: String, to textView: NSTextView) {
      textView.textContentStorage?.performEditingTransaction {
        textView.textStorage?.append(NSAttributedString(string: text, attributes: textView.typingAttributes))
      }
    }

    override var bodyText: BodyText? {
      currentText.map { BodyText($0) }
    }

    override func currentAnchor() -> BodyAnchor {
      guard
        let textView, let clip = scrollView?.contentView,
        let layoutManager = textView.textLayoutManager, let content = layoutManager.textContentManager
      else { return .top }
      let edge = clip.bounds.minY - textView.textContainerInset.height
      let top = edge + clip.contentInsets.top
      guard top > 0, let fragment = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: top)) else {
        return BodyAnchor(distance: -edge)
      }
      let frame = fragment.layoutFragmentFrame
      let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
      let row = fragment.textLineFragments.first { frame.minY + $0.typographicBounds.maxY > top }
        ?? fragment.textLineFragments.last
      return BodyAnchor(
        offset: start + (row?.characterRange.location ?? 0),
        distance: frame.minY + (row?.typographicBounds.minY ?? 0) - edge,
      )
    }

    override func scroll(to anchor: BodyAnchor) {
      guard
        let textView, let scrollView, let layoutManager = textView.textLayoutManager
      else { return }
      let clip = scrollView.contentView
      guard !anchor.isAtStart else {
        scrollView.scrollDocument(to: -clip.contentInsets.top)
        return
      }
      textView.scrollRangeToVisible(NSRange(location: anchor.offset, length: 0))
      for _ in 0 ..< 4 {
        layoutManager.textViewportLayoutController.layoutViewport()
        guard let rowTop = top(ofRowAt: anchor.offset, in: textView) else { return }
        let y = rowTop - anchor.distance
        let before = clip.bounds.minY
        guard abs(y - before) >= 0.5 else { return }
        scrollView.scrollDocument(to: y)
        guard abs(clip.bounds.minY - before) >= 0.5 else { return }
      }
    }

    private func top(ofRowAt offset: Int, in textView: NSTextView) -> CGFloat? {
      guard
        let layoutManager = textView.textLayoutManager, let content = layoutManager.textContentManager,
        let location = content.location(content.documentRange.location, offsetBy: offset),
        let fragment = layoutManager.textLayoutFragment(for: location)
      else { return nil }
      let column = content.offset(from: fragment.rangeInElement.location, to: location)
      let row = fragment.textLineFragments.last { $0.characterRange.location <= column }
      return fragment.layoutFragmentFrame.minY + (row?.typographicBounds.minY ?? 0) + textView.textContainerInset.height
    }
  }
}
