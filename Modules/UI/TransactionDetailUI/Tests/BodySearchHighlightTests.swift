import AppKit
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

struct BodySearchTermsTests {
  @Test
  func `a viewer marks the positive body conditions of its side`() {
    let terms = BodySearchTerms(rules: FilterQueryLanguage.parse(
      #"req-body~coupon resp-body=~"error_\\w+" body:ok resp-body!~secret header~json url~users resp-body>5"#
    ))

    #expect(terms.request == [
      BodySearchTerm(kind: .contains, value: "coupon"),
      BodySearchTerm(kind: .equals, value: "ok"),
    ])
    #expect(terms.response == [
      BodySearchTerm(kind: .regex, value: #"error_\w+"#),
      BodySearchTerm(kind: .equals, value: "ok"),
    ])
  }

  @Test
  func `a viewer marks three terms, and the same term once`() {
    let terms = BodySearchTerms(rules: FilterQueryLanguage.parse("body~a body~a body~b body^c body$d"))

    #expect(terms.response.map(\.value) == ["a", "b", "c"])
    #expect(terms.request == terms.response)
  }

  @Test
  func `text searched in bodies is marked first, in both bodies`() {
    let filter = TrafficFilter(
      searchText: "token",
      searchTarget: .bodies,
      rules: FilterQueryLanguage.parse("resp-body~a resp-body~b resp-body~c"),
    )

    let terms = BodySearchTerms(filter: filter)

    #expect(terms.request == [BodySearchTerm(kind: .contains, value: "token")])
    #expect(terms.response.map(\.value) == ["token", "a", "b"])
  }

  @Test
  func `text searched elsewhere is not marked`() {
    let rules = FilterQueryLanguage.parse("body~a")
    for target in [TrafficSearchTarget.urlAndHost, .headers] {
      let terms = BodySearchTerms(filter: TrafficFilter(searchText: "token", searchTarget: target, rules: rules))
      #expect(terms == BodySearchTerms(rules: rules))
    }
  }

  @Test
  func `a filter without body conditions marks nothing`() {
    #expect(BodySearchTerms(rules: FilterQueryLanguage.parse("method:GET host~api")) == BodySearchTerms())
  }
}

struct BodySearchMatcherTests {
  private func ranges(_ terms: [BodySearchTerm], in text: String, from start: Int = 0) -> [NSRange] {
    BodySearchMatcher.matches(of: terms, in: text, from: start).ranges
  }

  @Test
  func `contains finds every occurrence, whatever its case`() {
    let found = ranges([BodySearchTerm(kind: .contains, value: "error")], in: #"{"Error":"error_code","ERRORS":[]}"#)

    #expect(found == [NSRange(location: 2, length: 5), NSRange(location: 10, length: 5), NSRange(location: 23, length: 5)])
  }

  @Test
  func `the text's start, its end and the whole of it`() {
    let text = "alpha beta alpha"

    #expect(ranges([BodySearchTerm(kind: .prefix, value: "ALPHA")], in: text) == [NSRange(location: 0, length: 5)])
    #expect(ranges([BodySearchTerm(kind: .suffix, value: "alpha")], in: text) == [NSRange(location: 11, length: 5)])
    #expect(ranges([BodySearchTerm(kind: .prefix, value: "beta")], in: text).isEmpty)
    #expect(ranges([BodySearchTerm(kind: .equals, value: "Alpha Beta Alpha")], in: text) == [NSRange(location: 0, length: 16)])
    #expect(ranges([BodySearchTerm(kind: .equals, value: "alpha")], in: text).isEmpty)
  }

  @Test
  func `a regular expression ignores case unless it says otherwise`() {
    let text = #"{"id":17,"ID":204}"#

    #expect(ranges([BodySearchTerm(kind: .regex, value: #""id":\d+"#)], in: text).count == 2)
    #expect(ranges([BodySearchTerm(kind: .regex, value: #"(?-i)"id":\d+"#)], in: text) == [NSRange(location: 1, length: 7)])
    #expect(ranges([BodySearchTerm(kind: .regex, value: "(")], in: text).isEmpty)
    #expect(ranges([BodySearchTerm(kind: .regex, value: "x*")], in: text).isEmpty)
  }

  @Test
  func `a match that overlaps an earlier one is left out`() {
    let found = ranges(
      [BodySearchTerm(kind: .contains, value: "error_code"), BodySearchTerm(kind: .contains, value: "code")],
      in: "error_code and code",
    )

    #expect(found == [NSRange(location: 0, length: 10), NSRange(location: 15, length: 4)])
  }

  @Test
  func `of two matches that start together the longer is marked`() {
    let found = ranges(
      [BodySearchTerm(kind: .contains, value: "error"), BodySearchTerm(kind: .contains, value: "error_code")],
      in: "error_code and error",
    )

    #expect(found == [NSRange(location: 0, length: 10), NSRange(location: 15, length: 5)])
  }

  @Test
  func `a cancelled search stops and gives nothing`() {
    let terms = [BodySearchTerm(kind: .contains, value: "error"), BodySearchTerm(kind: .regex, value: "err\\w+")]

    #expect(BodySearchMatcher.matches(of: terms, in: "error one, error two", isCancelled: { true }).ranges.isEmpty)
  }

  @Test
  func `the search starts where the body does`() {
    let text = "X-Trace: needle\n\nneedle in the body"

    #expect(ranges([BodySearchTerm(kind: .contains, value: "needle")], in: text, from: 17) == [NSRange(location: 17, length: 6)])
    #expect(ranges([BodySearchTerm(kind: .prefix, value: "needle")], in: text, from: 17) == [NSRange(location: 17, length: 6)])
    #expect(ranges([BodySearchTerm(kind: .contains, value: "needle")], in: text, from: 400).isEmpty)
  }

  @Test
  func `no more than the limit is marked, and the rest is known to exist`() {
    let text = String(repeating: "ab ", count: 40)
    let term = BodySearchTerm(kind: .contains, value: "ab")

    let capped = BodySearchMatcher.matches(of: [term], in: text, limit: 25)
    #expect(capped.ranges.count == 25)
    #expect(capped.isTruncated)
    #expect(capped.ranges.last == NSRange(location: 72, length: 2))

    let whole = BodySearchMatcher.matches(of: [term], in: text, limit: 40)
    #expect(whole.ranges.count == 40)
    #expect(!whole.isTruncated)

    let pattern = BodySearchMatcher.matches(of: [BodySearchTerm(kind: .regex, value: "a.")], in: text, limit: 25)
    #expect(pattern.ranges.count == 25)
    #expect(pattern.isTruncated)
  }

  @Test
  func `ranges count UTF-16 units, as the text view does`() {
    let found = ranges([BodySearchTerm(kind: .contains, value: "쿠폰")], in: "😀 만료된 쿠폰")

    #expect(found == [NSRange(location: 7, length: 2)])
  }

  @Test
  func `a step past either end goes round`() {
    #expect(BodyMatchStep.index(after: nil, by: 1, count: 3) == 0)
    #expect(BodyMatchStep.index(after: nil, by: -1, count: 3) == 2)
    #expect(BodyMatchStep.index(after: 2, by: 1, count: 3) == 0)
    #expect(BodyMatchStep.index(after: 0, by: -1, count: 3) == 2)
    #expect(BodyMatchStep.index(after: 1, by: 1, count: 3) == 2)
  }
}

@MainActor
struct BodyMatchNavigatorTests {
  private func makeTextView(_ text: String) -> BaseBodyTextView {
    let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
    let layoutManager = NSLayoutManager()
    layoutManager.addTextContainer(container)
    let storage = NSTextStorage(string: text)
    storage.addLayoutManager(layoutManager)
    return BaseBodyTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), textContainer: container)
  }

  private func background(at location: Int, in textView: NSTextView) -> NSColor? {
    textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: location, effectiveRange: nil) as? NSColor
  }

  @Test
  func `the matches are marked over the text and counted, the first as the current one`() {
    let textView = makeTextView("error one, error two, error three")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)

    #expect(navigator.count == 3)
    #expect(navigator.current == 0)
    #expect(!navigator.isTruncated)
    #expect(background(at: 0, in: textView) == NSColor.findHighlightColor)
    #expect(background(at: 11, in: textView) == NSColor.findHighlightColor.withAlphaComponent(0.4))
    #expect(background(at: 6, in: textView) == nil)
    #expect(textView.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
  }

  @Test
  func `next and previous move the current match and go round`() {
    let textView = makeTextView("error one, error two, error three")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)

    navigator.showNext()
    #expect(navigator.current == 1)
    #expect(background(at: 11, in: textView) == NSColor.findHighlightColor)
    #expect(background(at: 0, in: textView) == NSColor.findHighlightColor.withAlphaComponent(0.4))

    navigator.showPrevious()
    navigator.showPrevious()
    #expect(navigator.current == 2)
    navigator.showNext()
    #expect(navigator.current == 0)
  }

  @Test
  func `replaced text is searched again, and the current match stays where it was`() {
    let textView = makeTextView("error one, error two, error three")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)
    navigator.showNext()
    navigator.showNext()

    textView.textStorage?.setAttributedString(NSAttributedString(string: "error {…}, error two"))
    navigator.textDidChange(in: textView)

    #expect(navigator.count == 2)
    #expect(navigator.current == 1)
    #expect(background(at: 11, in: textView) == NSColor.findHighlightColor)
  }

  @Test
  func `a fold above the current match, or below it, leaves it the current one`() {
    let textView = makeTextView("error a, error b, error c, error d")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)
    navigator.showNext()
    navigator.showNext()
    #expect(navigator.current == 2)

    textView.textStorage?.setAttributedString(NSAttributedString(string: "{…}, error b, error c, error d"))
    navigator.textDidChange(in: textView)
    #expect(navigator.count == 3)
    #expect(navigator.current == 1)
    #expect(background(at: 14, in: textView) == NSColor.findHighlightColor)

    textView.textStorage?.setAttributedString(NSAttributedString(string: "{…}, error b, error c, {…}"))
    navigator.textDidChange(in: textView)
    #expect(navigator.count == 2)
    #expect(navigator.current == 1)
    #expect(background(at: 14, in: textView) == NSColor.findHighlightColor)

    textView.textStorage?.setAttributedString(NSAttributedString(string: "error a, error b, error c, {…}"))
    navigator.textDidChange(in: textView)
    #expect(navigator.count == 3)
    #expect(navigator.current == 2)
    #expect(background(at: 18, in: textView) == NSColor.findHighlightColor)
  }

  @Test
  func `no terms and no matches leave the text unmarked`() {
    let textView = makeTextView("error one")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)

    navigator.setTerms([BodySearchTerm(kind: .contains, value: "absent")], startingAt: 0)
    #expect(navigator.count == 0)
    #expect(navigator.current == nil)
    #expect(background(at: 0, in: textView) == nil)

    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    #expect(navigator.count == 1)
    navigator.setTerms([], startingAt: 0)
    #expect(navigator.count == 0)
    #expect(background(at: 0, in: textView) == nil)
  }

  @Test
  func `find next steps through the marks only for the mounted viewer`() {
    let textView = makeTextView("error one, error two")
    let other = makeTextView("error")
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)

    #expect(navigator.canPerform(.nextMatch, in: textView))
    #expect(navigator.canPerform(.previousMatch, in: textView))
    #expect(!navigator.canPerform(.showFindInterface, in: textView))
    #expect(!navigator.canPerform(.nextMatch, in: other))
    #expect(navigator.perform(.nextMatch, in: textView))
    #expect(navigator.current == 1)

    navigator.detach(textView)
    #expect(navigator.count == 0)
    #expect(!navigator.perform(.nextMatch, in: textView))
  }

  @Test
  func `with the find bar open, find next is the find bar's`() {
    let textView = makeTextView("error one, error two")
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    scrollView.documentView = textView
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    navigator.attach(textView)
    #expect(navigator.canPerform(.nextMatch, in: textView))

    scrollView.findBarView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 24))
    scrollView.isFindBarVisible = true
    #expect(!navigator.canPerform(.nextMatch, in: textView))
    #expect(!navigator.canPerform(.previousMatch, in: textView))
    #expect(!navigator.perform(.nextMatch, in: textView))
    #expect(navigator.current == 0)

    scrollView.isFindBarVisible = false
    #expect(navigator.perform(.nextMatch, in: textView))
    #expect(navigator.current == 1)
  }

  @Test
  func `a regular expression is searched off the main actor and marked when it is found`() async throws {
    let textView = makeTextView(#"{"id":17,"ID":204}"#)
    let navigator = BodyMatchNavigator()
    navigator.setTerms([BodySearchTerm(kind: .regex, value: #""id":\d+"#)], startingAt: 0)
    navigator.attach(textView)

    for _ in 0 ..< 200 where navigator.count == 0 {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(navigator.count == 2)
    #expect(background(at: 1, in: textView) == NSColor.findHighlightColor)
  }

  @Test
  func `a first match far down a TextKit 1 text is not scrolled to on opening`() {
    let json = makeTextView("error")
    #expect(BodyMatchNavigator.revealsAtOnce(NSRange(location: 0, length: 5), in: json))
    #expect(BodyMatchNavigator.revealsAtOnce(NSRange(location: BodyMatchNavigator.revealLength, length: 5), in: json))
    #expect(!BodyMatchNavigator.revealsAtOnce(NSRange(location: BodyMatchNavigator.revealLength + 1, length: 5), in: json))
    let plain = BaseBodyTextView()
    #expect(plain.textLayoutManager != nil)
    #expect(BodyMatchNavigator.revealsAtOnce(NSRange(location: 5_000_000, length: 5), in: plain))
  }

  @Test
  func `a text on show isn't moved to a match that is found later`() async throws {
    let terms = [BodySearchTerm(kind: .contains, value: "needle")]
    let text = String(repeating: "a line\n", count: 500) + "needle"
    let request = BodyRequest(
      subject: BodySubject(transactionID: UUID(), part: .response),
      endpoint: BodyEndpoint(part: .response, host: "api.example.com", route: "GET /rows"),
      input: HTTPBodyInput(
        data: Data(text.utf8),
        contentType: .plainText,
        contentTypeHeader: nil,
        contentEncodingHeader: nil,
      ),
      head: [],
      mode: .raw,
      isDump: false,
    )
    let page = BodyPage(request, raw: text, decoded: nil, opening: BodyOpeningPlan(terms: terms).late)
    let navigator = BodyMatchNavigator()
    let viewer = TextViewer(
      text: text,
      matchNavigator: navigator,
      showing: BodyShowing(page, places: BodyReadingPlaces(), terms: terms),
    )
    let host = NSHostingView(rootView: viewer.frame(width: 400, height: 200))
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let clip = try #require(scrollView(in: host)).contentView

    #expect(navigator.count == 1)
    #expect(navigator.current == nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(clip.bounds.minY == 0)
    navigator.showNext()
    #expect(clip.bounds.minY > 100)
  }

  private func scrollView(in view: NSView) -> NSScrollView? {
    view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
  }

  @Test
  func `the viewbar's buttons give the body the focus`() {
    let textView = makeTextView("error one, error two")
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
      styleMask: [.titled],
      backing: .buffered,
      defer: true,
    )
    window.isReleasedWhenClosed = false
    window.contentView?.addSubview(textView)
    let navigator = BodyMatchNavigator()
    navigator.attach(textView)
    navigator.setTerms([BodySearchTerm(kind: .contains, value: "error")], startingAt: 0)
    #expect(window.firstResponder !== textView)

    navigator.showNext()

    #expect(window.firstResponder === textView)
    #expect(navigator.current == 1)
  }
}
