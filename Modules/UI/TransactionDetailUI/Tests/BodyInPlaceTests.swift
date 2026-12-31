import AppKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import ProxyEngine
@testable import TransactionDetailUI

@Suite(.serialized)
@MainActor
struct BodyInPlaceTests {
  @Test(arguments: [ContentType.json, .plainText])
  func `rows are shown by one text view`(type: ContentType) async throws {
    let first = try row(1, type: type, body: type == .json ? items(40) : lines(400, "first"))
    let second = try row(2, type: type, body: type == .json ? items(60) : lines(300, "second"))
    let host = try await HostedBody(first)
    let textView = try #require(host.textView)
    #expect(textView.string.contains(type == .json ? "price" : "first"))
    host.choose(second)
    try await host.until { textView.string != "" && host.shows(second) }
    #expect(host.textView === textView)
    #expect(host.textViews.count == 1)
  }

  @Test(arguments: [ResponsePart.request, .response, .sideBySide])
  func `after a switch only the chosen row's body is there`(part: ResponsePart) async throws {
    let first = try row(1, type: .plainText, body: "private payload of the first", path: "/a")
    let second = try row(2, type: .plainText, body: "second payload", path: "/b")
    let host = try await HostedBody(first, part: part)
    #expect(host.text.contains("private payload"))
    host.choose(second)
    try await host.until { host.text.contains("second payload") && !host.text.contains("private payload") }
    #expect(!host.text.contains("token"))
  }

  @Test
  func `no frame is empty between two bodies that are here`() async throws {
    let host = try await HostedBody(row(1, body: items(200)))
    for number in 2 ... 12 {
      try host.choose(row(number, body: items(200 + number)))
      host.layout()
      #expect(host.textView?.string.isEmpty == false)
      #expect(host.textViews.count == 1)
      try await Task.sleep(for: .milliseconds(15))
    }
  }

  @Test
  func `a long body takes the place of another at once`() async throws {
    let host = try await HostedBody(row(1, body: items(6000)))
    let coordinator = try #require(host.coordinator)
    let next = try PreparedContent(prettyJSON: #require(JSONPrettyPrinter.prettyPrint(Data(items(6010).utf8))))
    let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    coordinator.setContent(next)
    #expect(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - before < 1_000_000_000)
    #expect(host.text == next.source)
  }

  @Test
  func `Raw is over with the row it was picked for`() async throws {
    let first = try row(1, body: items(40))
    let second = try row(2, body: items(41))
    let host = try await HostedBody(first)
    try host.press("Raw")
    try await host.until { host.text.hasPrefix("HTTP/1.1 200") }
    host.choose(second)
    try await host.until { host.shows(second) }
    host.choose(first)
    try await host.until { host.shows(first) }
  }

  @Test
  func `the text stays where it is while its preview loads`() async throws {
    let markup = "<html><body>" + lines(300, "<p>a line</p>") + "</body></html>"
    let row = try row(1, type: .html, body: markup)
    let host = try await HostedBody(row)
    let textView = try #require(host.textView)
    let line = "<p>a line</p> 200 "
    host.scroll(to: line, below: 30)
    let height = try #require(host.height(of: line))
    #expect(host.scrollOffset > 100)

    try host.press("Preview")
    host.layout()
    while !host.isPreviewShown, !host.labels.contains("Loading...") {
      #expect(host.textView === textView)
      #expect(host.height(of: line) == height)
      try await Task.sleep(for: .milliseconds(10))
      host.layout()
    }
    try await host.until { host.isPreviewShown }

    try host.press("Pretty")
    try await host.until { host.shows(row) }
    let there = try #require(host.height(of: line))
    #expect(abs(there - height) < 1)
  }

  @Test
  func `a preview that stands in for the next one is left alone`() async throws {
    let core = Core()
    let first = try row(1, type: .html, body: "<p>first</p>")
    let second = try row(2, type: .html, body: "<p>second</p>", isHere: false)
    let host = try await HostedBody(first, loader: core.loader)
    try host.press("Preview")
    try await host.until { host.isPreviewShown }
    let webView = try #require(host.webView)
    #expect(webView.url == first.transaction.url)

    host.choose(second)
    try await host.until { host.labels.contains("Loading...") }
    #expect(webView.url == first.transaction.url)
    core.answer(with: second.body)
    try await host.until { host.isPreviewShown }
    #expect(webView.url == second.transaction.url)
  }

  @Test
  func `the keyboard stays in a body that another viewer shows`() async throws {
    let host = try await HostedBody(row(1, body: items(40)))
    host.focusBody()
    #expect(host.bodyHasFocus)
    let text = try row(2, type: .plainText, body: lines(80, "an error"))
    host.choose(text)
    try await host.until { host.shows(text) }
    #expect(host.bodyHasFocus)
    let json = try row(3, body: items(41))
    host.choose(json)
    try await host.until { host.shows(json) }
    #expect(host.bodyHasFocus)
  }

  @Test
  func `a body leaves the keyboard where it is`() async throws {
    let host = try await HostedBody(row(1, body: items(40)))
    let text = try row(2, type: .plainText, body: lines(80, "an error"))
    host.choose(text)
    try await host.until { host.shows(text) }
    #expect(!host.bodyHasFocus)
  }

  @Test
  func `the text starts where the line numbers end`() async throws {
    var last = try row(1, body: items(3))
    let host = try await HostedBody(last)
    for (id, count) in [(2, 400), (3, 30), (4, 3), (5, 400)] {
      if count == 30 {
        host.scroll(to: #""price" : 300"#)
        #expect(host.gapAfterLineNumbers == 0)
      }
      last = try row(id, body: items(count))
      host.choose(last)
      try await host.until { host.shows(last) }
      #expect(host.gapAfterLineNumbers == 0)
    }
  }

  @Test(arguments: [ContentType.json, .plainText])
  func `the text of one row can't be taken under another's name`(type: ContentType) async throws {
    let first = try row(1, type: type, body: type == .json ? items(80) : lines(80, "first"))
    let second = try row(2, type: type, body: type == .json ? #"["second"]"# : lines(80, "second"), isHere: false)
    let core = Core()
    let host = try await HostedBody(first, loader: core.loader)
    let textView = try #require(host.textView)
    let old = textView.string
    #expect(host.labels.contains(old))
    textView.selectAll(nil)
    #expect(copied(from: textView) == old)

    host.choose(second)
    host.layout()
    #expect(textView.string == old)
    expectHeld(textView)

    try await host.until { host.labels.contains("Loading...") }
    #expect(!host.labels.contains(old))
    expectHeld(textView)

    core.answer(with: second.body)
    try await host.until { host.shows(second) }
    #expect(host.textView === textView)
    #expect(!textView.isHeld)
    #expect(textView.selectedRange().length == 0)
    textView.selectAll(nil)
    #expect(copied(from: textView)?.contains("second") == true)
  }

  private func expectHeld(_ textView: BaseBodyTextView) {
    #expect(textView.isHeld)
    #expect(textView.selectedRange().length == 0)
    textView.selectAll(nil)
    textView.setSelectedRange(NSRange(location: 0, length: 5))
    textView.setAccessibilitySelectedTextRange(NSRange(location: 0, length: 5))
    #expect(textView.selectedRange().length == 0)
    #expect(copied(from: textView) == nil)
    let copy = NSMenuItem(title: "", action: #selector(NSText.copy(_:)), keyEquivalent: "")
    #expect(!textView.validateUserInterfaceItem(copy))
    #expect(textView.validRequestor(forSendType: .string, returnType: nil) == nil)
    let find = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    find.tag = NSTextFinder.Action.showFindInterface.rawValue
    textView.performTextFinderAction(find)
    #expect(textView.enclosingScrollView?.isFindBarVisible != true)
  }

  private func copied(from textView: NSTextView) -> String? {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    guard textView.writeSelection(to: pasteboard, types: textView.writablePasteboardTypes) else { return nil }
    return pasteboard.string(forType: .string)
  }

  @Test
  func `a body on its way isn't called missing`() async throws {
    let core = Core()
    let host = try await HostedBody(row(1, body: items(3), isHere: false), loader: core.loader, waits: false)
    for _ in 0 ..< 20 {
      host.layout()
      #expect(!host.labels.contains("No response body"))
      try await Task.sleep(for: .milliseconds(15))
    }
    core.answer(with: nil)
    try await host.until { host.labels.contains("The captured body is no longer available.") }
    #expect(!host.labels.contains("No response body"))

    let empty = try row(2, body: nil)
    host.choose(empty)
    try await host.until { host.labels.contains("No response body") }
  }

  @Test
  func `the next call of an endpoint has the field at the same height`() async throws {
    let first = try row(1, body: items(120, before: 3))
    let second = try row(2, body: items(150, before: 40))
    let host = try await HostedBody(first)
    host.scroll(to: #""price" : 70"#, below: 30)
    let height = try #require(host.height(of: #""price" : 70"#))
    #expect(abs(height - 30) < 20)

    host.choose(second)
    try await host.until { host.shows(second) }
    let there = try #require(host.height(of: #""price" : 70"#))
    #expect(abs(there - height) < 1)
  }

  @Test(arguments: [ContentType.json, .plainText])
  func `a body that was slow to come opens there too`(type: ContentType) async throws {
    let core = Core()
    let first = try row(1, type: type, body: type == .json ? items(300) : lines(900, "text"))
    let second = try row(2, type: type, body: type == .json ? items(320) : lines(950, "text"), isHere: false)
    let host = try await HostedBody(first, loader: core.loader)
    let line = type == .json ? #""price" : 70"# : "text 70 "
    host.scroll(to: line, below: 30)
    let height = try #require(host.height(of: line))

    host.choose(second)
    try await host.until { host.labels.contains("Loading...") }
    core.answer(with: second.body)
    try await host.until { host.shows(second) }
    let there = try #require(host.height(of: line))
    #expect(abs(there - height) < 1)
  }

  @Test
  func `the other version of a changed response takes the place of the one on show`() async throws {
    let original = try row(1, body: items(120, before: 3))
    let changed = try row(1, body: items(150, before: 40))
    original.transaction.modifiedResponse = ModifiedResponse(
      statusCode: 500,
      statusMessage: nil,
      headers: [("Content-Type", "application/json")],
      body: changed.body,
    )
    let host = try await HostedBody(original)
    let textView = try #require(host.textView)
    host.scroll(to: #""price" : 70"#, below: 30)
    let height = try #require(host.height(of: #""price" : 70"#))

    host.model.showsModified = true
    try await host.until { host.shows(changed) }
    #expect(host.textViews == [textView])
    let there = try #require(host.height(of: #""price" : 70"#))
    #expect(abs(there - height) < 1)

    try host.press("Raw")
    try await host.until { host.text.hasPrefix("HTTP/1.1 500") }
    let rawTextView = try #require(host.textView)
    host.model.showsModified = false
    try await host.until { host.text.hasPrefix("HTTP/1.1 200") }
    #expect(host.textViews == [rawTextView])
  }

  @Test
  func `an event stream whose head was edited shows the events that come`() async throws {
    let start = "data: 1\n\n"
    let transaction = try row(1, type: .plainText, body: start).transaction
    transaction.responseHeaders = [("Content-Type", "text/event-stream")]
    transaction.completionTime = nil
    transaction.connectionState = .responseHeaderReceived
    transaction.appliedRules = [AppliedRule(ruleID: UUID(), ruleName: "Pause", kind: .breakpoint, phase: .response)]
    transaction.modifiedResponse = ModifiedResponse(
      statusCode: 201,
      statusMessage: nil,
      headers: [("Content-Type", "text/event-stream"), ("X-Seen", "1")],
      body: nil,
    )
    let host = try await HostedBody(
      Row(transaction: transaction, body: Data(start.utf8)),
      showsModified: true,
    )
    #expect(host.text == start)

    let more = start + "data: 2\n\n"
    transaction.responseBody = Data(more.utf8)
    transaction.responseSize = more.utf8.count
    try await host.until { host.text == more }
    try host.press("Raw")
    try await host.until { host.text.hasPrefix("HTTP/1.1 201") && host.text.hasSuffix(more) }
    #expect(host.text.contains("X-Seen: 1"))
  }

  @Test
  func `a value can be saved from both versions, and watched in the original`() async throws {
    let original = try row(1, body: items(4))
    let changed = try row(1, body: items(5))
    original.transaction.modifiedResponse = ModifiedResponse(
      statusCode: 200,
      statusMessage: nil,
      headers: [("Content-Type", "application/json")],
      body: changed.body,
    )
    let host = try await HostedBody(original)
    func menu() throws -> [String] {
      let index = (host.text as NSString).range(of: #""price""#).location
      return try #require(host.coordinator).menuItems(atCharacter: index).map(\.title)
    }
    #expect(try menu() == ["Copy Value", "Copy Path", "", "Save as Variable…", "Watch Value", "Add as Column"])

    host.model.showsModified = true
    try await host.until { host.shows(changed) }
    #expect(try menu() == ["Copy Value", "Copy Path", "", "Save as Variable…"])
  }

  @Test
  func `the filter's text is marked in a changed response too`() async throws {
    let original = try row(1, type: .plainText, body: "as the server sent it")
    original.transaction.modifiedResponse = ModifiedResponse(
      statusCode: 200,
      statusMessage: nil,
      headers: [("Content-Type", "text/plain")],
      body: Data("as a rule made it".utf8),
    )
    let host = try await HostedBody(original, terms: [BodySearchTerm(kind: .contains, value: "rule")])
    #expect(!host.labels.contains("1 of 1"))
    host.model.showsModified = true
    try await host.until { host.labels.contains("1 of 1") }
  }

  @Test
  func `another endpoint opens at its top`() async throws {
    let host = try await HostedBody(row(1, body: items(120)))
    host.scroll(to: #""price" : 70"#)
    let second = try row(2, body: items(130), path: "/orders/2")
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(host.scrollOffset == 0)
  }

  @Test
  func `plain text keeps its line`() async throws {
    let host = try await HostedBody(row(1, type: .plainText, body: lines(900, "first")))
    host.scroll(to: "first 700 ")
    let height = try #require(host.height(of: "first 700 "))
    let second = try row(2, type: .plainText, body: lines(1000, "the second one, a longer text"))
    host.choose(second)
    try await host.until { host.shows(second) }
    let there = try #require(host.height(of: "text 700 "))
    #expect(abs(there - height) < 1)
  }

  @Test
  func `a row opens where it was left, also when the pane was away`() async throws {
    let first = try row(1, body: items(120))
    let host = try await HostedBody(first)
    host.scroll(to: #""price" : 70"#, below: 12)
    let left = host.scrollOffset
    #expect(left > 100)

    host.model.isPaneShown = false
    try await host.until { host.textView == nil }
    host.model.isPaneShown = true
    try await host.until { host.shows(first) }
    #expect(abs(host.scrollOffset - left) < 1)

    let other = try row(2, body: items(130), path: "/orders/2")
    host.choose(other)
    try await host.until { host.shows(other) }
    host.choose(first)
    try await host.until { host.shows(first) }
    #expect(abs(host.scrollOffset - left) < 1)
  }

  @Test
  func `branches stay folded by their place`() async throws {
    let host = try await HostedBody(row(1, body: #"{"meta":{"a":1,"b":2},"items":[1,2,3]}"#))
    let textView = try #require(host.textView)
    try #require(host.coordinator).toggleFold(at: 1)
    let folded = textView.string
    #expect(folded.contains("← 3 →"))
    let second = try row(2, body: #"{"before":true,"items":[4,5],"meta":{"a":1}}"#)
    host.choose(second)
    try await host.until { textView.string.contains("before") }
    #expect(textView.string.contains(#""items" : [ ← 2 → ]"#))
    #expect(textView.string.contains(#""meta" : {"#))
  }

  @Test
  func `the filter's first match still decides where a body opens`() async throws {
    let first = try row(1, body: items(120))
    let second = try row(2, body: items(150))
    let host = try await HostedBody(first, terms: [BodySearchTerm(kind: .contains, value: #""price" : 90"#)])
    try await host.until { host.isInSight(#""price" : 90"#) }
    host.scroll(to: #""price" : 5,"#)
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(host.isInSight(#""price" : 90"#))
  }

  @Test(arguments: [false, true])
  func `the filter's first match is seen below the find bar`(isScrolled: Bool) async throws {
    let first = try row(1, type: .plainText, body: lines(200, "line"))
    let second = try row(2, type: .plainText, body: "needle\n" + lines(200, "line"))
    let host = try await HostedBody(first, terms: [BodySearchTerm(kind: .contains, value: "needle")])
    if isScrolled {
      host.scroll(to: "line 100 ")
    }
    host.showFindBar()
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(host.isFindBarVisible)
    #expect(host.isInSight("needle"))
  }

  @Test
  func `the find bar stays for the endpoint's calls and closes for another's`() async throws {
    let host = try await HostedBody(row(1, body: items(60)))
    let scrollView = try #require(host.textView?.enclosingScrollView)
    host.showFindBar()
    #expect(scrollView.isFindBarVisible)

    let second = try row(2, body: items(61))
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(scrollView.isFindBarVisible)

    let other = try row(3, body: items(62), path: "/orders/3")
    host.choose(other)
    try await host.until { host.shows(other) }
    #expect(!scrollView.isFindBarVisible)
  }

  @Test
  func `the find bar and what is typed in it outlast a slow body`() async throws {
    let core = Core()
    let second = try row(2, body: items(61), isHere: false)
    let host = try await HostedBody(row(1, body: items(60)), loader: core.loader)
    host.showFindBar()
    let field = try #require(host.findField)
    #expect(field.currentEditor() != nil)
    field.stringValue = "price"

    host.choose(second)
    try await host.until { host.labels.contains("Loading...") }
    core.answer(with: second.body)
    try await host.until { host.shows(second) }
    #expect(host.findField === field)
    #expect(field.stringValue == "price")
    #expect(field.currentEditor() != nil)
  }

  @Test
  func `the find bar goes over to the viewer of another kind of text`() async throws {
    let first = try row(1, body: items(60))
    let error = try row(2, type: .plainText, body: lines(80, "an error"))
    let host = try await HostedBody(first)
    host.showFindBar()
    let query = host.findField?.stringValue
    #expect(query != nil)
    let left = host.scrollOffset

    host.choose(error)
    try await host.until { host.shows(error) }
    #expect(host.isFindBarVisible)
    #expect(host.findField?.stringValue == query)
    #expect(host.findField?.currentEditor() != nil)
    #expect(host.isAtTop)
    host.focusBody()
    host.choose(first)
    try await host.until { host.shows(first) }
    #expect(host.isFindBarVisible)
    #expect(host.bodyHasFocus)
    #expect(abs(host.scrollOffset - left) < 1)

    let list = host.focusList()
    host.choose(error)
    try await host.until { host.shows(error) }
    #expect(host.isFindBarVisible)
    #expect(host.hasFocus(list))

    let other = try row(3, body: items(20), path: "/orders/1")
    host.choose(other)
    try await host.until { host.shows(other) }
    #expect(!host.isFindBarVisible)
    #expect(host.hasFocus(list))
  }

  @Test
  func `a body that comes under the find bar has nothing folded`() async throws {
    let first = try row(1, body: #"{"items":[1,2,3],"meta":{"a":1,"b":2}}"#)
    let host = try await HostedBody(first)
    try #require(host.coordinator).toggleFold(at: 1)
    #expect(host.text.contains("← 3 →"))
    host.showFindBar()
    #expect(host.shows(first))

    try #require(host.coordinator).toggleFold(at: 1)
    #expect(host.text.contains("← 3 →"))
    let second = try row(2, body: #"{"items":[4,5],"meta":{"a":3}}"#)
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(host.isFindBarVisible)

    let error = try row(3, type: .plainText, body: "an error")
    host.choose(error)
    try await host.until { host.shows(error) }
    host.choose(first)
    try await host.until { host.shows(first) }
    #expect(host.isFindBarVisible)

    host.textView?.enclosingScrollView?.isFindBarVisible = false
    host.choose(second)
    try await host.until { host.shows(second) }
  }

  @Test(arguments: [ContentType.json, .plainText])
  func `the find bar doesn't change where a body opens`(type: ContentType) async throws {
    let text = type == .json ? items(60) : lines(200, "line")
    let (near, far) = type == .json ? (#""price" : 1"#, #""price" : 30"#) : ("line 5 ", "line 100 ")
    let first = try row(1, type: type, body: text)
    let second = try row(2, type: type, body: text)
    let other = try row(3, type: type, body: text, path: "/orders/1")
    let host = try await HostedBody(first)

    for part in [near, far] {
      if part == far {
        host.scroll(to: far, below: 60)
      }
      let height = try #require(host.height(of: part))
      host.showFindBar()
      #expect(host.topInset > 20)
      #expect(host.height(of: part) == height)

      host.choose(second)
      try await host.until { host.shows(second) }
      #expect(host.isFindBarVisible)
      try #expect(abs(#require(host.height(of: part)) - height) < 1)

      host.choose(other)
      try await host.until { host.shows(other) }
      #expect(!host.isFindBarVisible)
      #expect(host.isAtTop)

      host.showFindBar()
      host.choose(first)
      try await host.until { host.shows(first) }
      #expect(!host.isFindBarVisible)
      try #expect(abs(#require(host.height(of: part)) - height) < 1)
    }
  }

  @Test
  func `a find bar never takes the keyboard from a field`() async throws {
    let error = try row(2, type: .plainText, body: lines(80, "an error"))
    let host = try await HostedBody(row(1, body: items(60)))
    host.showFindBar()
    let field = host.focusField()
    #expect(field.currentEditor() != nil)
    host.choose(error)
    try await host.until { host.shows(error) }
    #expect(field.currentEditor() != nil)
  }

  @Test
  func `a form is rows in Pretty and the text as sent in Raw, and gives way to other bodies`() async throws {
    let form = try row(1, type: .formUrlEncoded, body: "full+name=Ann%20Lee&city=")
    let host = try await HostedBody(form, waits: false)
    try await host.until { host.labels.isSuperset(of: ["full name", "city"]) }
    #expect(host.textViews.isEmpty)

    try host.press("Raw")
    try await host.until { host.text.hasSuffix("\nfull+name=Ann%20Lee&city=") }
    #expect(host.text.hasPrefix("HTTP/1.1 200"))
    try host.press("Pretty")
    try await host.until { host.textViews.isEmpty }
    #expect(host.labels.contains("full name"))

    let other = try row(2, body: items(3))
    host.choose(other)
    try await host.until { host.shows(other) }
    #expect(!host.labels.contains("full name"))
    let next = try row(3, type: .formUrlEncoded, body: "team=core")
    host.choose(next)
    try await host.until { host.textViews.isEmpty && host.labels.contains("team") }
    let empty = try row(4, body: nil)
    host.choose(empty)
    try await host.until { host.labels.contains("No response body") }
    #expect(!host.labels.contains("team"))
  }

  @Test(arguments: [ConnectionState.completed, .failed])
  func `a form is text until all of it is here, and stays text when it broke off`(end: ConnectionState) async throws {
    let row = try row(1, type: .formUrlEncoded, body: "team=core&pa")
    row.transaction.completionTime = nil
    row.transaction.connectionState = .responseHeaderReceived
    let host = try await HostedBody(row)
    #expect(host.text == "team=core&pa")

    let whole = end == .completed ? "team=core&page=2" : "team=core&page"
    row.transaction.responseBody = Data(whole.utf8)
    row.transaction.responseSize = whole.utf8.count
    row.transaction.completionTime = Date()
    row.transaction.connectionState = end
    if end == .completed {
      try await host.until { host.textViews.isEmpty && host.labels.contains("page") }
    } else {
      try await host.until { host.text == whole }
    }
  }

  @Test
  func `a form shorter than its headers say is text`() async throws {
    let row = try row(1, type: .formUrlEncoded, body: "team=core&page=2")
    row.transaction.responseHeaders?.append(("Content-Length", "400"))
    let host = try await HostedBody(row)
    #expect(host.text == "team=core&page=2")
  }

  @Test
  func `an image and other bytes have no modes, and the next call's text has them again`() async throws {
    let host = try await HostedBody(row(1, body: items(40)))
    #expect(host.labels.isSuperset(of: ["Pretty", "Raw", "Copy"]))

    let png = try PictureFile.data(.png, width: 64, height: 48)
    let image = try row(2, type: .image("png"), bytes: png)
    host.choose(image)
    try await host.until { host.labels.contains("Copy Image") }
    #expect(host.labels.contains { $0.hasPrefix("image/png · 64×48 · ") })
    #expect(host.labels.isDisjoint(with: ["Pretty", "Raw", "Preview", "Copy"]))

    let bytes = try row(3, type: .binary, bytes: Data([0x00, 0x01, 0x02, 0xFF]))
    host.choose(bytes)
    try await host.until { host.labels.contains("Copy") }
    #expect(host.labels.isDisjoint(with: ["Pretty", "Raw", "Preview", "Copy Image"]))
    #expect(host.textViews.isEmpty)

    let next = try row(4, body: items(41))
    host.choose(next)
    try await host.until { host.shows(next) }
    #expect(host.labels.isSuperset(of: ["Pretty", "Raw"]))
  }

  @Test
  func `an image is one once all of it is here`() async throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let transaction = try row(1, type: .image("png"), bytes: png.prefix(60)).transaction
    transaction.completionTime = nil
    transaction.connectionState = .responseHeaderReceived
    let host = try await HostedBody(Row(transaction: transaction, body: nil), waits: false)
    try await host.until { host.labels.contains("Copy") }
    #expect(!host.labels.contains("Copy Image"))

    transaction.responseBody = png
    transaction.responseSize = png.count
    transaction.completionTime = Date()
    transaction.connectionState = .completed
    try await host.until { host.labels.contains("Copy Image") }
  }

  @Test
  func `a response grows in place`() async throws {
    let whole = lines(900, "part")
    let start = String(whole.prefix(whole.count / 2 + 7))
    let transaction = try row(1, type: .plainText, body: start).transaction
    transaction.completionTime = nil
    transaction.connectionState = .responseHeaderReceived
    let host = try await HostedBody(Row(transaction: transaction, body: Data(start.utf8)))
    let textView = try #require(host.textView)
    host.scroll(to: "part 300 ")
    let offset = host.scrollOffset
    #expect(offset > 100)
    let selection = (textView.string as NSString).range(of: "part 301 ")
    textView.setSelectedRange(selection)
    host.showFindBar()

    transaction.responseBody = Data(whole.utf8)
    transaction.responseSize = whole.utf8.count
    transaction.completionTime = Date()
    transaction.connectionState = .completed
    try await host.until { textView.string.count == whole.count }
    #expect(textView.string == whole)
    #expect(host.textView === textView)
    #expect(textView.selectedRange() == selection)
    #expect(abs(host.scrollOffset - offset) < 1)
    #expect(textView.enclosingScrollView?.isFindBarVisible == true)
  }

  @Test
  func `a growing response that is back at its start opens the next call at its start`() async throws {
    let whole = lines(900, "part")
    let start = String(whole.prefix(whole.count / 2 + 7))
    let transaction = try row(1, type: .plainText, body: start).transaction
    transaction.completionTime = nil
    transaction.connectionState = .responseHeaderReceived
    let host = try await HostedBody(Row(transaction: transaction, body: Data(start.utf8)))
    host.scroll(to: "part 300 ")
    #expect(host.scrollOffset > 100)

    transaction.responseBody = Data(whole.utf8)
    transaction.responseSize = whole.utf8.count
    transaction.completionTime = Date()
    transaction.connectionState = .completed
    try await host.until { host.text == whole }
    host.scroll(to: "part 0 ", below: 4)
    #expect(host.isAtTop)

    let second = try row(2, type: .plainText, body: lines(950, "part"))
    host.choose(second)
    try await host.until { host.shows(second) }
    #expect(host.isAtTop)
  }

  @Test
  func `JSON that arrives in parts keeps the value that is read`() async throws {
    let whole = items(400)
    let start = String(whole.prefix(whole.count / 2))
    let transaction = try row(1, body: start).transaction
    transaction.completionTime = nil
    transaction.connectionState = .responseHeaderReceived
    let host = try await HostedBody(Row(transaction: transaction, body: Data(start.utf8)))
    host.showFindBar()
    host.scroll(to: #""price":70,"#)
    #expect(host.scrollOffset > 100)
    let first = try #require(host.firstInSight(#""id":"#))
    #expect(first > 60)
    host.focusBody()

    transaction.responseBody = Data(whole.utf8)
    transaction.responseSize = whole.utf8.count
    transaction.completionTime = Date()
    transaction.connectionState = .completed
    try await host.until { host.shows(Row(transaction: transaction, body: Data(whole.utf8))) }
    #expect([first - 1, first].contains(host.firstInSight(#""id" : "#)))
    #expect(host.isFindBarVisible)
    #expect(host.bodyHasFocus)
  }

  @Test
  func `a text that is another one now keeps its line, with the caret there`() async throws {
    let transaction = try row(1, type: .plainText, body: lines(400, "before")).transaction
    let host = try await HostedBody(Row(transaction: transaction, body: transaction.responseBody))
    host.scroll(to: "before 200 ", below: 30)
    let height = try #require(host.height(of: "before 200 "))

    let edited = lines(400, "and after")
    transaction.responseBody = Data(edited.utf8)
    transaction.responseSize = edited.utf8.count
    try await host.until { host.text == edited }
    try #expect(abs(#require(host.height(of: "after 200 ")) - height) < 1)
    let caret = try #require(host.textView).selectedRange()
    #expect(caret.length == 0)
    #expect(host.isInSight((edited as NSString).substring(with: (edited as NSString).lineRange(for: caret))))
  }

  @Test
  func `a body cut inside a character keeps its charset`() {
    let text = "한국어 텍스트 👩‍💻"
    let bytes = Data(text.utf8)
    for count in 3 ... bytes.count {
      let shown = HTTPBodyString.text(of: bytes.prefix(count), contentTypeHeader: nil) ?? ""
      #expect(text.hasPrefix(shown) || text.unicodeScalars.starts(with: shown.unicodeScalars), "\(count) bytes")
    }
    #expect(HTTPBodyString
      .text(of: Data([0x63, 0x61, 0x66, 0xE9]), contentTypeHeader: "text/plain; charset=iso-8859-1") == "café")
  }

  @Test(arguments: [nil, "text/plain", "text/plain; charset=utf-8"])
  func `a body that ends in an accented letter keeps it`(contentType: String?) {
    let peru = Data([0x50, 0x65, 0x72, 0xFA])
    #expect(HTTPBodyString.text(of: peru, contentTypeHeader: contentType) == "Perú")
    #expect(HTTPBodyString.text(of: Data([0xE0]), contentTypeHeader: contentType) == "à")
  }

  private func items(_ count: Int, before: Int = 0) -> String {
    let extra = (0 ..< before).map { #""a\#($0)":\#($0),"# }.joined()
    let items = (0 ..< count).map { #"{"id":\#($0),"price":\#($0),"tags":["a","b"]}"# }.joined(separator: ",")
    return #"{\#(extra)"items":[\#(items)]}"#
  }

  private func lines(_ count: Int, _ text: String) -> String {
    (0 ..< count).map { "\(text) \($0) of a text" }.joined(separator: "\n")
  }

  private func row(
    _ number: Int,
    type: ContentType = .json,
    body: String?,
    path: String? = nil,
    isHere: Bool = true,
  ) throws -> Row {
    try row(number, type: type, bytes: body.map { Data($0.utf8) }, path: path, isHere: isHere)
  }

  private func row(
    _ number: Int,
    type: ContentType,
    bytes: Data?,
    path: String? = nil,
    isHere: Bool = true,
  ) throws -> Row {
    let url = try #require(URL(string: "https://api.example.com" + (path ?? "/users/\(number)")))
    let transaction = HttpTransaction(
      id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(number))),
      sequenceNumber: number,
      startTime: Date(timeIntervalSince1970: 0),
      method: "GET",
      url: url,
      host: "api.example.com",
      requestHeaders: [("Content-Type", header(for: type)), ("Authorization", "token")],
      requestBody: isHere ? bytes : nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    transaction.statusCode = 200
    transaction.contentType = type
    transaction.responseHeaders = [("Content-Type", header(for: type))]
    transaction.responseSize = bytes?.count ?? 0
    transaction.hasResponseBody = bytes != nil
    transaction.hasRequestBody = bytes != nil
    transaction.completionTime = Date(timeIntervalSince1970: 1)
    transaction.bodiesLoaded = isHere
    transaction.responseBody = isHere ? bytes : nil
    return Row(transaction: transaction, body: bytes)
  }

  private func header(for type: ContentType) -> String {
    switch type {
    case .json: "application/json"
    case .html: "text/html"
    case .formUrlEncoded: "application/x-www-form-urlencoded"
    case let .image(format): "image/\(format)"
    case .binary: "application/octet-stream"
    default: "text/plain"
    }
  }
}

private struct Row {
  let transaction: HttpTransaction
  let body: Data?
}

enum ResponsePart {
  case request
  case response
  case sideBySide
}

@MainActor
private final class Core {
  private var waiting: [(HttpTransaction, CheckedContinuation<Void, Never>)] = []

  var loader: TrafficBodyLoader {
    TrafficBodyLoader { [self] transaction in
      await withCheckedContinuation { waiting.append((transaction, $0)) }
    }
  }

  func answer(with body: Data?) {
    for (transaction, continuation) in waiting {
      if let body {
        transaction.responseBody = body
        transaction.requestBody = body
        transaction.bodiesLoaded = true
      }
      continuation.resume()
    }
    waiting = []
  }
}

@MainActor
private final class HostedBody {
  @MainActor
  @Observable
  final class Model {
    var transaction: HttpTransaction
    var isPaneShown = true
    var showsModified = false

    init(_ transaction: HttpTransaction) {
      self.transaction = transaction
    }
  }

  private struct Pane: View {
    let model: Model
    let part: ResponsePart
    @State private var sections: DetailSections = .init()

    var body: some View {
      if !model.isPaneShown {
        Text(verbatim: "Timeline")
      } else {
        switch part {
        case .request: RequestBodyView(transaction: model.transaction)
        case .response: ResponseBodyView(transaction: model.transaction, showsModified: model.showsModified)
        case .sideBySide: TransactionSideBySidePane(transaction: model.transaction, sections: $sections)
        }
      }
    }
  }

  let model: Model
  private let places: BodyReadingPlaces = .init()
  private let window: NSWindow
  private let host: NSView

  init(
    _ row: Row,
    part: ResponsePart = .response,
    loader: TrafficBodyLoader = .none,
    terms: [BodySearchTerm] = [],
    showsModified: Bool = false,
    waits: Bool = true,
  ) async throws {
    model = Model(row.transaction)
    model.showsModified = showsModified
    var filter = BodySearchTerms()
    filter.response = terms
    let host = NSHostingView(
      rootView: Pane(model: model, part: part)
        .environment(\.bodyReadingPlaces, places)
        .environment(\.trafficBodyLoader, loader)
        .environment(\.bodySearchTerms, filter)
        .environment(\.saveAsVariable, SaveAsVariableAction { _ in })
        .environment(\.trafficFieldAction, TrafficFieldAction { _, _ in })
        .frame(width: 560, height: 360)
    )
    host.frame = NSRect(x: 0, y: 0, width: 560, height: 360)
    self.host = host
    window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    layout()
    if waits {
      try await until { shows(row) }
    }
  }

  isolated deinit {
    window.close()
  }

  func choose(_ row: Row) {
    model.transaction = row.transaction
  }

  func layout() {
    host.layoutSubtreeIfNeeded()
  }

  func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 600 {
      layout()
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }

  private func views<Kind: NSView>(_ kind: Kind.Type, in view: NSView) -> [Kind] {
    view.subviews.flatMap { subview in
      ((subview as? Kind).map { [$0] } ?? []) + views(kind, in: subview)
    }
  }

  var textViews: [BaseBodyTextView] {
    views(BaseBodyTextView.self, in: host)
  }

  var textView: BaseBodyTextView? {
    textViews.first
  }

  var webView: PreviewWebView? {
    views(PreviewWebView.self, in: host).first
  }

  var isPreviewShown: Bool {
    webView?.isHeld == false
  }

  var coordinator: JSONBodyView.Coordinator? {
    (textView?.enclosingScrollView?.verticalRulerView as? JSONBodyRulerView)?.coordinator
  }

  var text: String {
    textViews.map(\.string).joined(separator: "\n")
  }

  func shows(_ row: Row) -> Bool {
    guard let textView, !textView.isHeld, let body = row.body else { return false }
    return textView.string == JSONPrettyPrinter.prettyPrint(body) ?? String(data: body, encoding: .utf8)
  }

  var labels: Set<String> {
    Set(elements.flatMap { element in
      ["accessibilityLabel", "accessibilityValue"].compactMap { Self.value(of: $0, in: element) as? String }
    })
  }

  func press(_ label: String) throws {
    let button: AnyObject = try #require(elements.first { element in
      Self.value(of: "accessibilityLabel", in: element) as? String == label
        && Self.value(of: "accessibilityRole", in: element) as? String == NSAccessibility.Role.button.rawValue
    })
    #expect(button.accessibilityPerformPress?() == true)
  }

  private var elements: [NSObject] {
    let enhanced = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    NSApplication.shared.perform(enhanced, with: NSNumber(true), with: "AXEnhancedUserInterface")
    layout()
    var elements = [NSObject]()
    func collect(_ element: NSObject) {
      elements.append(element)
      (Self.value(of: "accessibilityChildren", in: element) as? [NSObject])?.forEach(collect)
    }
    collect(host)
    return elements
  }

  private static func value(of name: String, in element: NSObject) -> Any? {
    element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
  }

  private var clip: NSClipView? {
    textView?.enclosingScrollView?.contentView
  }

  var scrollOffset: CGFloat {
    clip?.bounds.minY ?? -1
  }

  func scroll(to part: String, below distance: CGFloat = 0) {
    guard let textView, let clip, let scrollView = textView.enclosingScrollView else { return }
    if coordinator != nil, let container = textView.textContainer {
      textView.layoutManager?.ensureLayout(for: container)
    }
    textView.scrollRangeToVisible((textView.string as NSString).range(of: part))
    for _ in 0 ..< 4 {
      layout()
      guard let height = height(of: part) else { return }
      clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + height - distance))
      scrollView.reflectScrolledClipView(clip)
    }
    layout()
  }

  func height(of part: String) -> CGFloat? {
    guard let textView, let clip else { return nil }
    let range = (textView.string as NSString).range(of: part)
    guard range.length > 0, let window = textView.window else { return nil }
    let screen = textView.firstRect(forCharacterRange: NSRange(location: range.location, length: 0), actualRange: nil)
    let inText = textView.convert(window.convertFromScreen(screen), from: nil)
    return inText.minY - clip.bounds.minY
  }

  var gapAfterLineNumbers: CGFloat? {
    guard
      let textView, let scrollView = textView.enclosingScrollView,
      let ruler = scrollView.verticalRulerView
    else { return nil }
    return (textView.convert(NSPoint.zero, to: scrollView).x - ruler.frame.maxX).rounded()
  }

  var isAtTop: Bool {
    clip.map { $0.bounds.minY <= 0.5 - $0.contentInsets.top } == true
  }

  var topInset: CGFloat {
    clip?.contentInsets.top ?? 0
  }

  func firstInSight(_ key: String) -> Int? {
    (0 ..< 1000).first { isInSight("\(key)\($0),") }
  }

  func isInSight(_ part: String) -> Bool {
    guard let height = height(of: part), let clip else { return false }
    return height + 14 > topInset && height < clip.bounds.height
  }

  func focusBody() {
    window.makeFirstResponder(textView)
  }

  var bodyHasFocus: Bool {
    textView != nil && window.firstResponder === textView
  }

  func focusList() -> NSView {
    final class List: NSView {
      override var acceptsFirstResponder: Bool {
        true
      }
    }
    return focus(List())
  }

  func focusField() -> NSTextField {
    focus(NSTextField(string: "example.com"))
  }

  private func focus<Other: NSView>(_ view: Other) -> Other {
    view.frame = NSRect(x: 0, y: 0, width: 80, height: 20)
    host.addSubview(view)
    window.makeFirstResponder(view)
    return view
  }

  func hasFocus(_ view: NSView) -> Bool {
    window.firstResponder === view
  }

  var isFindBarVisible: Bool {
    textView?.enclosingScrollView?.isFindBarVisible == true
  }

  var findField: NSTextField? {
    textView?.enclosingScrollView?.findBarView.flatMap { views(NSTextField.self, in: $0).first { $0.isEditable } }
  }

  func showFindBar() {
    guard let textView else { return }
    let sender = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    sender.tag = NSTextFinder.Action.showFindInterface.rawValue
    textView.performTextFinderAction(sender)
    layout()
  }
}
