import AppKit

struct BodyShowing {
  let page: BodyPage.ID
  let subject: BodySubject
  let endpoint: BodyEndpoint
  let isRaw: Bool
  let opening: BodyOpening
  let bodyStart: Int
  let places: BodyReadingPlaces
  var terms: [BodySearchTerm] = []
  var isHeld = false

  init(
    _ page: BodyPage,
    places: BodyReadingPlaces,
    terms: [BodySearchTerm] = [],
    isHeld: Bool = false,
  ) {
    self.page = page.id
    subject = page.request.subject
    endpoint = page.request.endpoint
    isRaw = page.mode == .raw
    opening = page.opening
    bodyStart = page.request.bodyStart
    self.places = places
    self.terms = terms
    self.isHeld = isHeld
  }
}

final class BodyScrollView: NSScrollView {
  var didLayOut: (() -> Void)?
  var findBarDidChange: (() -> Void)?

  override func layout() {
    super.layout()
    didLayOut?()
  }

  override var isFindBarVisible: Bool {
    didSet { findBarDidChange?() }
  }
}

extension NSScrollView {
  func scrollDocument(to y: CGFloat) {
    let clip = contentView
    let bounds = NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size)
    clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
    reflectScrolledClipView(clip)
  }
}

extension NSTextStorage {
  func replaceAll(with text: NSAttributedString) {
    beginEditing()
    deleteCharacters(in: NSRange(location: 0, length: length))
    setAttributedString(text)
    endEditing()
  }
}

@MainActor
class BaseBodyViewerCoordinator: NSObject, BodyReader {
  weak var scrollView: NSScrollView?
  weak var textView: NSTextView?
  private weak var findController: TextViewerFindController?
  private(set) weak var matchNavigator: BodyMatchNavigator?

  private(set) var showing: BodyShowing?
  private var opened: BodyOpening = .top
  private var pending: BodyOpening?

  var bodyText: BodyText? {
    nil
  }

  func currentAnchor() -> BodyAnchor {
    .top
  }

  func scroll(to _: BodyAnchor) {
  }

  func displayedRange(of range: NSRange) -> NSRange? {
    range
  }

  func prepareToScroll(to _: NSRange) {
  }

  func connect(
    _ controller: TextViewerFindController?,
    _ navigator: BodyMatchNavigator?,
    to textView: NSTextView,
  ) {
    if findController !== controller {
      findController?.detach(textView)
    }
    findController = controller
    controller?.attach(textView)
    (textView.enclosingScrollView as? BodyScrollView)?.findBarDidChange = { [weak controller, weak textView] in
      guard let controller, let textView else { return }
      controller.findBarDidChange(in: textView)
    }
    if matchNavigator !== navigator {
      matchNavigator?.detach(textView)
    }
    matchNavigator = navigator
    (textView as? BaseBodyTextView)?.matchNavigator = navigator
    navigator?.attach(textView)
  }

  func disconnect(from textView: NSTextView) {
    leavePage()
    showing = nil
    findController?.detach(textView)
    findController = nil
    matchNavigator?.detach(textView)
    matchNavigator = nil
  }

  func turn(to next: BodyShowing, setText: (BodyOpening) -> Void) {
    leavePage()
    let isUnderFindBar = findController?.bodyWillChange(to: next.endpoint) == true
    let opening = isUnderFindBar ? next.opening.unfolded : next.opening
    hold(false)
    let isPaneResizing = resizing?.isOver == false
    wrapToPane()
    resizing = nil
    showing = next
    setText(opening)
    open(opening)
    setPaneResizing(isPaneResizing)
    hold(next.isHeld)
  }

  func update(_ next: BodyShowing) {
    showing = next
    hold(next.isHeld)
    if !next.isHeld {
      matchNavigator?.setTerms(next.terms, startingAt: next.bodyStart)
    }
  }

  func didLayOut() {
    if let pending, hasSize {
      self.pending = nil
      move(to: pending)
    }
    followPane()
  }

  static let liveWrapLength = 100_000

  private var resizing: PaneResizing?

  private struct PaneResizing {
    let anchor: BodyAnchor
    var width: CGFloat
    var isOver = false
  }

  func setPaneResizing(_ isResizing: Bool) {
    guard isResizing != (resizing?.isOver == false), let textView, let scrollView, hasSize else { return }
    if isResizing {
      let width = scrollView.contentView.bounds.width
      resizing = PaneResizing(anchor: resizing?.anchor ?? currentAnchor(), width: width)
      if (textView.textStorage?.length ?? 0) > Self.liveWrapLength {
        textView.textContainer?.widthTracksTextView = false
      }
    } else {
      resizing?.isOver = true
      scrollView.needsLayout = true
    }
  }

  private func followPane() {
    guard var resizing, let textView, let scrollView, let container = textView.textContainer else { return }
    let waited = !container.widthTracksTextView
    if resizing.isOver {
      wrapToPane()
    }
    let width = scrollView.contentView.bounds.width
    if width != resizing.width, resizing.isOver || !waited {
      resizing.width = width
      scroll(to: resizing.anchor)
    }
    self.resizing = resizing.isOver ? nil : resizing
  }

  private func wrapToPane() {
    guard let textView, let container = textView.textContainer, !container.widthTracksTextView else { return }
    container.size.width = textView.bounds.width - textView.textContainerInset.width * 2
    container.widthTracksTextView = true
  }

  private var hasSize: Bool {
    guard let clip = scrollView?.contentView else { return false }
    return clip.bounds.width > 1 && clip.bounds.height > 1
  }

  private func open(_ opening: BodyOpening) {
    guard let textView, let showing else { return }
    let isCurrent = opening.terms == showing.terms
    let nothingIsFolded = opening.anchor.foldedLines.isEmpty
    matchNavigator?.open(
      showing.terms,
      startingAt: showing.bodyStart,
      in: textView,
      matches: isCurrent && nothingIsFolded ? opening.matches : nil,
      firstMatch: !isCurrent ? .reveal : opening.match == nil ? .stay : .onShow,
    )
    if hasSize {
      pending = nil
      move(to: opening)
    } else {
      pending = opening
    }
    if !showing.isRaw {
      showing.places.opened(showing.subject, by: self)
    }
  }

  func move(to opening: BodyOpening) {
    guard let textView else { return }
    if let match = opening.match, let shown = displayedRange(of: match) {
      scroll(to: .top)
      prepareToScroll(to: shown)
      textView.scrollRangeToVisible(shown)
    } else {
      scroll(to: opening.anchor)
    }
    opened = opening
    opened.anchor = currentAnchor()
    let start = displayedRange(of: NSRange(location: opened.anchor.offset, length: 0))?.location ?? 0
    textView.setSelectedRange(NSRange(location: start, length: 0))
  }

  func reading(of subject: BodySubject) -> BodyReading? {
    guard let showing, showing.subject == subject else { return nil }
    return reading()
  }

  private func reading() -> BodyReading? {
    guard let showing, !showing.isRaw, let text = bodyText else { return nil }
    let opened = pending ?? opened
    return BodyReading(
      text: text,
      anchor: pending?.anchor ?? currentAnchor(),
      opened: opened.anchor,
      wanted: opened.wanted,
      movement: opened.movement,
    )
  }

  private func leavePage() {
    guard let showing, let reading = reading() else { return }
    showing.places.leave(showing.subject, reading, by: self)
  }

  private func hold(_ isHeld: Bool) {
    (textView as? BaseBodyTextView)?.isHeld = isHeld
  }
}
