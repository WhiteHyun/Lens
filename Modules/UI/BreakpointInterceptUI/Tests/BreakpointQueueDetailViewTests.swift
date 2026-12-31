import AppKit
import CustomDump
import ProxyEngine
import SwiftUI
import Testing
import TransactionDetailUI
@testable import BreakpointInterceptUI

@MainActor
struct BreakpointQueueDetailViewTests {
  private static let first = held(
    url: "https://api.example.com/orders?page=1&sort=asc",
    headers: [("Host", "api.example.com"), ("X-Trace", "first"), ("Accept", "*/*")],
    body: "{}",
  )
  private static let next = held(
    url: "https://api.example.com/users?q=1%2B1",
    headers: [("Host", "api.example.com")],
    body: "next",
  )
  private static let response = held(
    .response,
    url: "https://api.example.com/cart",
    headers: [("Content-Type", "application/json")],
    body: "{}",
  )

  @MainActor
  @Observable
  fileprivate final class Page {
    var interception: BreakpointInterception
    @ObservationIgnored var answers: [BreakpointQueueAnswer] = []
    @ObservationIgnored var answeredIDs: [UUID] = []
    @ObservationIgnored let store: BreakpointQueueEditorStore = .init()
    @ObservationIgnored let rulePlace: RuleLinks.Place?
    @ObservationIgnored var openedRules: [UUID] = []

    init(_ interception: BreakpointInterception, rulePlace: RuleLinks.Place?) {
      self.interception = interception
      self.rulePlace = rulePlace
    }

    var ruleLinks: RuleLinks? {
      rulePlace.map { place in
        RuleLinks(
          places: { ids in Dictionary(uniqueKeysWithValues: ids.map { ($0, place) }) },
          open: { [weak self] in self?.openedRules.append($0) },
        )
      }
    }
  }

  private struct PageView: View {
    let page: Page

    var body: some View {
      let shown = page.interception
      BreakpointQueueDetailView(
        interception: shown,
        editorStore: page.store,
        listedCount: 2,
        answer: { answer in
          page.answers.append(answer)
          page.answeredIDs.append(shown.id)
        },
      )
      .environment(\.ruleLinks, page.ruleLinks)
    }
  }

  @MainActor
  private struct Editor {
    let window: TestWindow
    private let page: Page

    init(
      _ interception: BreakpointInterception,
      tab: RequestInterceptTab? = .headers,
      responseTab: ResponseInterceptTab? = .headers,
      rulePlace: RuleLinks.Place? = nil,
      height: CGFloat = 320,
    ) async throws {
      let page = Page(interception, rulePlace: rulePlace)
      page.store.requestTab = tab
      page.store.responseTab = responseTab
      self.page = page
      window = try await TestWindow(NSSize(width: 640, height: height)) {
        PageView(page: page).frame(height: height, alignment: .top)
      }
    }

    var answers: [BreakpointQueueAnswer] {
      page.answers
    }

    var answeredIDs: [UUID] {
      page.answeredIDs
    }

    var openedRules: [UUID] {
      page.openedRules
    }

    var showsBody: Bool {
      window.view(NSTextView.self) { $0.isEditable && !$0.isFieldEditor } != nil
    }

    func edited(_ interception: BreakpointInterception) -> BreakpointInterception? {
      page.store.edited(interception)
    }

    func field(showing text: String) -> NSTextField? {
      window.view(NSTextField.self) { $0.isEditable && $0.stringValue == text }
    }

    @discardableResult
    func focusField(showing text: String) throws -> NSTextField {
      let shown = try #require(field(showing: text))
      window.window.makeFirstResponder(shown)
      return shown
    }

    func focusBody() throws {
      let body = try #require(window.view(NSTextView.self) { $0.isEditable && !$0.isFieldEditor })
      window.window.makeFirstResponder(body)
    }

    func type(_ text: String, over old: String) async throws {
      try focusField(showing: old)
      let editor = try #require(window.window.firstResponder as? NSTextView)
      editor.selectAll(nil)
      editor.insertText(text, replacementRange: editor.selectedRange())
      try await window.settle()
    }

    func typeInBody(_ text: String) async throws {
      let body = try #require(window.window.firstResponder as? NSTextView)
      body.insertText(text, replacementRange: NSRange(location: 0, length: 0))
      try await window.settle()
    }

    func show(_ interception: BreakpointInterception) async throws {
      page.interception = interception
      try await window.settle()
    }

    func showAtOnce(_ interception: BreakpointInterception) {
      page.interception = interception
      window.window.contentView?.layoutSubtreeIfNeeded()
    }

    func choose(_ tab: RequestInterceptTab) async throws {
      page.store.requestTab = tab
      try await window.settle()
    }

    func chooseInResponse(_ tab: ResponseInterceptTab) async throws {
      page.store.responseTab = tab
      try await window.settle()
    }

    func body(showing text: String) async throws -> NSTextView {
      try await textView { $0.isEditable && !$0.isFieldEditor && $0.string == text }
    }

    func textView(where isWanted: (NSTextView) -> Bool) async throws -> NSTextView {
      while true {
        if let textView = window.view(NSTextView.self, where: isWanted) {
          return textView
        }
        try await window.settle()
      }
    }

    func addParameter(to interception: BreakpointInterception) async throws {
      page.store.requestState(for: interception).address.appendRow()
      try await window.settle()
    }

    func endEditing() async throws {
      window.window.makeFirstResponder(nil)
      try await window.settle()
    }
  }

  private static func held(
    _ phase: BreakpointPhase = .request,
    method: String = "POST",
    url: String,
    headers: [(String, String)],
    body: String?,
    status: UInt = 200,
    requestHeaders: [(String, String)] = [("Content-Type", "text/plain")],
    requestBody: String? = nil,
  ) -> BreakpointInterception {
    BreakpointInterception(
      id: UUID(),
      transactionId: UUID(),
      phase: phase,
      matchedRule: BreakpointRule(name: "test"),
      method: method,
      url: url,
      headers: headers,
      body: body.map { Data($0.utf8) },
      statusCode: phase == .response ? status : nil,
      statusMessage: phase == .response ? "OK" : nil,
      requestHeaders: phase == .response ? requestHeaders : nil,
      requestBody: requestBody.map { Data($0.utf8) },
    )
  }

  @Test(arguments: [NSEvent.ModifierFlags(), .command])
  func `pressed again and again, a key answers what is shown by then`(modifiers: NSEvent.ModifierFlags) async throws {
    let editor = try await Editor(Self.first)
    try await editor.window.pressReturn(modifiers)
    try await editor.show(Self.response)
    try await editor.window.pressReturn(modifiers)
    try await editor.show(Self.next)
    try await editor.window.pressReturn(modifiers)
    #expect(editor.answeredIDs == [Self.first.id, Self.response.id, Self.next.id])
  }

  @Test
  func `an address typed for one request stays with it`() async throws {
    let editor = try await Editor(Self.first)
    try await editor.type("https://api.example.com/orders?page=2", over: Self.first.url)
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=2")

    try await editor.show(Self.next)
    #expect(editor.field(showing: Self.next.url) != nil)
    #expect(editor.edited(Self.next) == nil)

    #expect(try await !editor.window.undo())
    #expect(editor.field(showing: Self.next.url) != nil)

    try await editor.endEditing()
    #expect(editor.edited(Self.next) == nil)
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=2")
  }

  @Test
  func `a header typed for one request stays with it`() async throws {
    let editor = try await Editor(Self.first)
    try await editor.type("typed", over: "first")

    try await editor.show(Self.next)
    try await editor.endEditing()

    #expect(editor.edited(Self.next) == nil)
    #expect(editor.edited(Self.first)?.headers.map(\.1) == ["api.example.com", "typed", "*/*"])
  }

  @Test
  func `a parameter typed for one request stays with it`() async throws {
    let editor = try await Editor(Self.first, tab: .query)
    try await editor.type("desc", over: "asc")

    try await editor.show(Self.next)
    #expect(editor.field(showing: "1+1") != nil)
    try await editor.endEditing()

    #expect(editor.edited(Self.next) == nil)
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=1&sort=desc")
  }

  @Test
  func `a parameter just added stays as its row is clicked`() async throws {
    let editor = try await Editor(Self.first, tab: .query)
    try editor.focusField(showing: Self.first.url)
    try await editor.window.settle()
    try await editor.addParameter(to: Self.first)

    let name = try #require(editor.window.view(NSTextField.self) {
      $0.placeholderString == "Key" && $0.stringValue.isEmpty
    })
    editor.window.window.makeFirstResponder(name)
    try await editor.window.settle()
    let fieldEditor = try #require(name.currentEditor() as? NSTextView)
    fieldEditor.insertText("limit", replacementRange: fieldEditor.selectedRange())
    try await editor.window.settle()
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=1&sort=asc&limit=")
  }

  @Test
  func `⌘Z in a field takes the edit back`() async throws {
    let editor = try await Editor(Self.first)
    try await editor.type("https://api.example.com/orders?page=2", over: Self.first.url)

    #expect(try await editor.window.undo())
    #expect(editor.field(showing: Self.first.url) != nil)
    #expect(editor.edited(Self.first) == nil)

    #expect(try await editor.window.redo())
    #expect(editor.field(showing: "https://api.example.com/orders?page=2") != nil)
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=2")
  }

  @Test
  func `⌘Z in a parameter doesn't bring back the last request's`() async throws {
    let editor = try await Editor(Self.first, tab: .query)
    try await editor.type("7", over: "1")
    #expect(editor.edited(Self.first)?.url == "https://api.example.com/orders?page=7&sort=asc")

    try await editor.show(Self.next)
    #expect(try await !editor.window.undo())
    #expect(editor.field(showing: "1+1") != nil)
    #expect(editor.edited(Self.next) == nil)
  }

  @Test
  func `⌘Z in the body takes back what was typed for the shown one only`() async throws {
    let editor = try await Editor(Self.first, tab: .body)
    try editor.focusBody()
    try await editor.typeInBody("typed ")
    #expect(editor.edited(Self.first)?.body == Data("typed {}".utf8))

    try await editor.show(Self.next)
    #expect(try await !editor.window.undo())

    try await editor.typeInBody("typed ")
    #expect(editor.edited(Self.next)?.body == Data("typed next".utf8))
    #expect(try await editor.window.undo())
    #expect(editor.edited(Self.next) == nil)
    #expect(editor.edited(Self.first)?.body == Data("typed {}".utf8))
  }

  private static let longText: String = .init(repeating: "Paper lamp\n", count: 30000)
  private static let long = held(url: "https://api.example.com/import", headers: [], body: longText)

  @Test(.timeLimit(.minutes(1)))
  func `the keyboard waits in the body until a long one is read`() async throws {
    let editor = try await Editor(Self.first, tab: .body)
    try editor.focusBody()
    let body = try #require(editor.window.window.firstResponder as? NSTextView)

    editor.showAtOnce(Self.long)
    #expect(!body.isEditable)
    #expect(body.string.isEmpty)

    #expect(try await editor.body(showing: Self.longText) === body)
    #expect(editor.edited(Self.long) == nil)
    try await editor.typeInBody("typed ")
    #expect(editor.edited(Self.long)?.body == Data("typed \(Self.longText)".utf8))
    #expect(editor.edited(Self.first) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func `another tab leaves the edit of a long body alone`() async throws {
    let editor = try await Editor(Self.long, tab: .body)
    try await editor.window.window.makeFirstResponder(editor.body(showing: Self.longText))
    try await editor.typeInBody("typed ")

    try await editor.choose(.raw)
    try await editor.choose(.body)
    _ = try await editor.body(showing: "typed \(Self.longText)")
    #expect(editor.edited(Self.long)?.body == Data("typed \(Self.longText)".utf8))
  }

  @Test(arguments: RequestInterceptTab.allCases)
  func `no tab pushes the buttons out of the dock`(tab: RequestInterceptTab) async throws {
    let held = Self.held(
      url: "https://api.example.com/orders",
      headers: [("Content-Type", "application/json"), ("Authorization", "Basic dXNlcjpwYXNz")],
      body: #"{"id":"#,
    )
    let editor = try await Editor(held, tab: tab, height: 240)
    try editor.window.click(NSPoint(x: 600, y: 22))
    #expect(editor.answers == [.resume])
  }

  @Test
  func `a body that isn't text leaves the buttons in the dock`() async throws {
    let image = BreakpointInterception.held(
      method: "PUT",
      url: "https://api.example.com/avatar",
      headers: [("Content-Type", "image/png")],
      body: Data([0x89, 0x50, 0x4E, 0x47, 0, 0xFF]),
    )
    let editor = try await Editor(image, tab: .body, height: 240)
    try editor.window.click(NSPoint(x: 600, y: 22))
    #expect(editor.answers == [.resume])
  }

  @Test(arguments: ResponseInterceptTab.allCases)
  func `no tab covers the response's status or the buttons`(tab: ResponseInterceptTab) async throws {
    let editor = try await Editor(Self.response, responseTab: tab, height: 240)
    let status = try #require(editor.field(showing: "200"))
    #expect(status.enclosingScrollView == nil)
    let place = status.convert(status.bounds, to: nil)
    #expect(place.maxY < 210)
    #expect(place.minY > 160)
    try editor.window.click(NSPoint(x: 600, y: 22))
    #expect(editor.answers == [.resume])
  }

  @Test(.timeLimit(.minutes(1)))
  func `a held response's body is in sight at the dock's least height`() async throws {
    let editor = try await Editor(Self.response, responseTab: .body, height: 240)
    let body = try await editor.body(showing: "{}")
    let scroller = try #require(body.enclosingScrollView)
    #expect(scroller.enclosingScrollView == nil)

    let status = try #require(editor.field(showing: "200"))
    let place = scroller.convert(scroller.bounds, to: nil)
    #expect(place.maxY < status.convert(status.bounds, to: nil).minY)
    #expect(place.minY > 44)
    #expect(place.height > 24)
  }

  @Test(.timeLimit(.minutes(1)))
  func `a held response stands beside its request, and each scrolls on its own`() async throws {
    let held = Self.held(
      .response,
      url: "https://api.example.com/cart",
      headers: [("Content-Type", "application/json")],
      body: "{}",
      requestBody: "a paper lamp",
    )
    let editor = try await Editor(held, tab: nil, responseTab: nil, height: 240)
    let request = try await editor.textView { !$0.isEditable && $0.string.contains("a paper lamp") }
    let response = try await editor.body(showing: "{}")

    let scrollers = try [request, response].map { try #require($0.enclosingScrollView) }
    #expect(scrollers.allSatisfy { $0.enclosingScrollView == nil })
    let places = scrollers.map { $0.convert($0.bounds, to: nil) }
    #expect(places[0].maxX <= 256)
    #expect((256 ... 280).contains(places[1].minX))
    #expect(places[0].minY < places[1].maxY && places[1].minY < places[0].maxY)
  }

  @Test(.timeLimit(.minutes(1)))
  func `what is typed in a held response stays with it, whatever is shown meanwhile`() async throws {
    let next = Self.held(.response, url: "https://api.example.com/users", headers: [("Server", "lens")], body: "next")
    let editor = try await Editor(Self.response, responseTab: .body)
    try editor.focusBody()
    try await editor.typeInBody("typed ")

    try await editor.chooseInResponse(.raw)
    try await editor.chooseInResponse(.body)
    _ = try await editor.body(showing: "typed {}")
    editor.window.window.setContentSize(NSSize(width: 520, height: 320))
    try await editor.window.settle()
    _ = try await editor.body(showing: "typed {}")

    try await editor.show(next)
    _ = try await editor.body(showing: "next")
    #expect(editor.edited(next) == nil)
    try await editor.show(Self.response)
    _ = try await editor.body(showing: "typed {}")
    #expect(editor.edited(Self.response)?.body == Data("typed {}".utf8))
    #expect(editor.edited(next) == nil)
  }

  @Test
  func `a value revealed in one request is hidden in the next`() async throws {
    func answer(to token: String) -> BreakpointInterception {
      Self.held(
        .response,
        url: "https://api.example.com/cart",
        headers: [("Server", "lens")],
        body: "{}",
        requestHeaders: [("Authorization", "Bearer \(token)")],
      )
    }
    let editor = try await Editor(answer(to: "first"))
    try await editor.window.press(labeled: "Reveal Authorization")
    let revealed = try await editor.window.element(labeled: "Hide Authorization")
    #expect(revealed != nil)

    try await editor.show(answer(to: "next"))
    let hidden = try await editor.window.element(labeled: "Reveal Authorization")
    #expect(hidden != nil)
  }

  @Test
  func `until a tab is chosen the editor opens on a body there is to edit, else on the headers`() async throws {
    let url = "https://api.example.com/users"
    let withoutBody = [
      Self.held(method: "GET", url: url, headers: [("Accept", "*/*")], body: nil),
      Self.held(.response, url: url, headers: [("Server", "lens")], body: nil, status: 204),
      Self.held(.response, method: "HEAD", url: url, headers: [("Content-Length", "12")], body: nil),
      Self.held(.response, url: url, headers: [("Content-Type", "text/event-stream")], body: nil),
    ]
    let editor = try await Editor(Self.first, tab: nil, responseTab: nil)
    #expect(editor.showsBody)
    let fieldEditor = editor.window.window.firstResponder as? NSTextView
    #expect(fieldEditor?.isFieldEditor != false)

    for held in withoutBody {
      try await editor.show(held)
      let header = held.headers[0].1
      #expect(!editor.showsBody, "\(header)")
      #expect(editor.field(showing: header) != nil, "\(header)")
      try await editor.show(Self.response)
      #expect(editor.showsBody, "\(header)")
    }
  }

  @Test
  func `a long request body beside a held response waits until its tab is chosen`() async throws {
    let held = Self.held(
      .response,
      url: "https://api.example.com/import",
      headers: [("Content-Type", "application/json")],
      body: "{}",
      requestBody: Self.longText,
    )
    let editor = try await Editor(held, tab: nil, responseTab: nil)
    #expect(editor.showsBody)
    let element = try await editor.window.element("sideBySideHeldRequestSection-headers")
    let headers = try #require(element)
    #expect(headers.isAccessibilitySelected?() == true)
  }

  @Test
  func `a chosen tab stays for the next ones`() async throws {
    let editor = try await Editor(Self.first, tab: nil)
    try await editor.window.press("heldRequestSection-headers")
    #expect(editor.field(showing: "first") != nil)

    try await editor.show(Self.next)
    #expect(!editor.showsBody)
    #expect(editor.field(showing: "api.example.com") != nil)
  }

  @Test
  func `the rule's name opens the rule and answers nothing`() async throws {
    let editor = try await Editor(Self.first, rulePlace: .activeSpace)
    try await editor.type("typed", over: "first")
    try await editor.window.press("heldRuleName")
    expectNoDifference(editor.openedRules, [Self.first.matchedRule.id])
    #expect(editor.answers.isEmpty)
    #expect(editor.edited(Self.first)?.headers.map(\.1) == ["api.example.com", "typed", "*/*"])
  }

  @Test(arguments: [RuleLinks.Place.deleted, .otherSpace])
  func `a rule that Rules can't show is only named`(place: RuleLinks.Place) async throws {
    let editor = try await Editor(Self.first, rulePlace: place)
    let button = try await editor.window.element("heldRuleName")
    #expect(button == nil)
  }

  @Test
  func `⌘↩ resumes from the body and leaves it alone`() async throws {
    let editor = try await Editor(Self.first, tab: .body)
    try editor.focusBody()
    try await editor.window.pressReturn(.command)
    #expect(editor.answers == [.resume])
    #expect(editor.edited(Self.first) == nil)
  }

  @Test(arguments: [NSEvent.ModifierFlags(), .option])
  func `Return in the body starts a line`(modifiers: NSEvent.ModifierFlags) async throws {
    let editor = try await Editor(Self.next, tab: .body)
    try editor.focusBody()
    try await editor.window.pressReturn(modifiers)
    #expect(editor.answers.isEmpty)
    #expect(editor.edited(Self.next)?.body == Data("\nnext".utf8))
  }

  @Test(arguments: [
    (NSEvent.ModifierFlags(), BreakpointQueueAnswer.resume),
    (.command, .resume),
    (.option, .resumeAll),
  ])
  func `Return in a field answers and leaves its text alone`(
    modifiers: NSEvent.ModifierFlags,
    answer: BreakpointQueueAnswer,
  ) async throws {
    let editor = try await Editor(Self.first)
    let address = try editor.focusField(showing: Self.first.url)
    try await editor.window.pressReturn(modifiers)
    #expect(editor.answers == [answer])
    #expect(address.stringValue == Self.first.url)
    #expect(editor.edited(Self.first) == nil)
  }

  @Test
  func `Return in the raw text answers`() async throws {
    let editor = try await Editor(Self.first, tab: .raw)
    let raw = try #require(editor.window.view(NSTextView.self) { $0.string.hasPrefix("POST ") })
    #expect(editor.window.window.makeFirstResponder(raw))
    try await editor.window.pressReturn()
    #expect(editor.answers == [.resume])
  }
}
