import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct KeptRequestEditorsTests {
  @Test
  func `a request comes back scrolled, selected and with the keyboard as it was left`() async throws {
    let page = try await Page(requests: 2)
    let first = try page.bodyText()
    let place = try #require(first.enclosingScrollView?.contentView)
    let top = place.bounds.origin
    first.scrollRangeToVisible((first.string as NSString).range(of: "line 150"))
    let scrolled = place.bounds.origin
    #expect(abs(scrolled.y - top.y) > 500)
    first.setSelectedRange(NSRange(location: 40, length: 12))
    #expect(page.window.makeFirstResponder(first))

    try await page.show(1)
    #expect(try page.bodyText() !== first)
    #expect(page.window.firstResponder === page.window)

    try await page.show(0)
    #expect(try page.bodyText() === first)
    #expect(place.bounds.origin == scrolled)
    #expect(first.selectedRange() == NSRange(location: 40, length: 12))
    #expect(page.window.firstResponder === first)
  }

  @Test
  func `a request comes back scrolled as it was left, in a window that got shorter meanwhile`() async throws {
    let page = try await Page(requests: 2)
    let first = try page.bodyText()
    let place = try #require(first.enclosingScrollView?.contentView)
    first.scrollRangeToVisible((first.string as NSString).range(of: "line 100"))
    let left = place.bounds
    #expect(place.documentVisibleRect.minY > 500)

    try await page.show(1)
    page.window.setContentSize(NSSize(width: 640, height: 560))
    try await page.show(0)
    try await page.until("it has the height of the window now") { abs(place.bounds.height - (left.height - 80)) <= 1 }
    #expect(place.bounds.origin == left.origin)
  }

  @Test
  func `a request that comes back leaves the keyboard to who has it`() async throws {
    let page = try await Page(requests: 2)
    #expect(try page.window.makeFirstResponder(page.bodyText()))
    try await page.show(1)
    let other = try page.address()
    #expect(page.window.makeFirstResponder(other))
    let holder = page.window.firstResponder

    page.window.makeFirstResponder(page.search)
    try await page.show(0)
    try await page.settle()
    #expect((page.window.firstResponder as? NSTextView)?.delegate === page.search)
    #expect(page.window.firstResponder !== holder)
  }

  @Test
  func `a request that comes into view for a closed one has its keyboard`() async throws {
    let page = try await Page(requests: 2, saved: true)
    let first = try page.bodyText()
    #expect(page.window.makeFirstResponder(first))
    try await page.show(1)
    try page.write("more ", into: page.bodyText())
    page.store.send(.closeButtonTapped)
    try await page.until("the question is up") { page.hasDialog }

    page.store.send(.unsavedChoiceMade(.discard))
    try await page.until("the keyboard is back") { page.window.firstResponder === first }
  }

  @Test
  func `a request that comes into view with a question has its keyboard after the answer`() async throws {
    let page = try await Page(requests: 2, saved: true)
    try await page.show(1)
    let second = try page.bodyText()
    try page.write("more ", into: second)
    try await page.show(0)
    page.store.send(.closeTabButtonTapped(page.tabs[1]))
    try await page.until("the question is up") { page.hasDialog }
    try await page.settle()
    #expect(page.window.firstResponder !== second)

    page.store.send(.unsavedChoiceMade(.cancel))
    try await page.until("the keyboard is back") { page.window.firstResponder === second }
  }

  @Test
  func `a request that comes into view while its page is off has its keyboard once it is on`() async throws {
    let page = try await Page(requests: 2)
    let first = try page.bodyText()
    #expect(page.window.makeFirstResponder(first))
    try await page.show(1)
    page.cover.isPageOff = true
    #expect(page.window.makeFirstResponder(page.search))
    try await page.show(0)
    try await page.settle()
    #expect((page.window.firstResponder as? NSTextView)?.delegate === page.search)

    page.window.makeFirstResponder(nil)
    try await page.settle()
    #expect(page.window.firstResponder !== first)
    page.cover.isPageOff = false
    try await page.until("the keyboard is back") { page.window.firstResponder === first }
  }

  @Test
  func `⌘Z takes back what was typed in the request in view, never in another`() async throws {
    let page = try await Page(requests: 2)
    try page.write("first ", into: page.bodyText())
    try await page.show(1)
    #expect(!page.canUndo)
    try page.write("second ", into: page.bodyText())
    #expect(page.bodies == ["first \(Page.text)", "second \(Page.text)"])

    page.undo()
    #expect(page.bodies == ["first \(Page.text)", Page.text])
    #expect(!page.canUndo)
    page.undo()
    #expect(page.bodies == ["first \(Page.text)", Page.text])

    try await page.show(0)
    try await page.until("the keyboard is back") { page.window.firstResponder is NSTextView }
    #expect(page.canUndo)
    page.undo()
    #expect(page.bodies == [Page.text, Page.text])
  }

  @Test
  func `what was typed in the address can be taken back after another request was looked at`() async throws {
    let page = try await Page(requests: 2)
    let address = try page.address()
    #expect(page.window.makeFirstResponder(address))
    try page.write("/more", into: #require(address.currentEditor() as? NSTextView), at: address.stringValue.utf16.count)
    #expect(page.addresses == ["https://example.com/0/more", "https://example.com/1"])

    try await page.show(1)
    try await page.show(0)
    #expect(address.currentEditor() != nil)
    page.undo()
    #expect(page.addresses == ["https://example.com/0", "https://example.com/1"])
  }

  @Test
  func `one ⌘S saves the request in view, however many are built`() async throws {
    let page = try await Page(requests: 5, saved: true)
    for index in 0 ..< 5 {
      try await page.show(index)
      page.store.send(.editor(.binding(.set(\.requestName, "Renamed \(index)"))))
    }
    #expect(page.editors.count == 5)
    page.actions = []
    try page.press("s", keyCode: 1)
    let saves = page.actions.filter { $0 == .tabs(.element(id: UUID(4), action: .editor(.saveChangesButtonTapped))) }
    #expect(saves.count == 1)
    #expect(page.actions.filter { "\($0)".contains("save") }.count == 1)
  }

  @Test
  func `the five requests used last stay built, and one that is closed doesn't`() async throws {
    let page = try await Page(requests: 7)
    for index in [0, 1, 2, 3, 4, 5, 6] {
      try await page.show(index)
    }
    #expect(page.editors.count == 5)
    #expect(page.editors.filter { !$0.isHidden }.count == 1)

    weak let closed = page.editors.first { !$0.isHidden }
    #expect(closed != nil)
    page.store.send(.closeTabButtonTapped(page.tabs[6]))
    page.store.send(.unsavedChoiceMade(.discard))
    try await page.until("its editor is gone") { closed == nil }
    #expect(page.editors.count == 4)
  }

  @Test
  func `only the request in view is there for VoiceOver`() async throws {
    let page = try await Page(requests: 3)
    for index in 0 ..< 3 {
      try await page.show(index)
    }
    try await page.until("it is there") { !page.elements("editRepeatURL").isEmpty }
    #expect(page.elements("editRepeatURL") == ["https://example.com/2"])
    #expect(page.elements("requestClose").count == 1)
  }

  @Test
  func `with the list in view nothing of a request shows, and it comes back as it was`() async throws {
    let page = try await Page(requests: 1)
    let text = try page.bodyText()
    page.store.send(.showList)
    try await page.until("it is out of view") { page.editors.allSatisfy(\.isHidden) }
    #expect(page.editors.count == 1)
    let middle = NSPoint(x: 400, y: 200)
    #expect(page.editors.allSatisfy { page.window.contentView?.hitTest(middle)?.isDescendant(of: $0) == false })

    try await page.show(0)
    #expect(try page.bodyText() === text)
  }

  @Test
  func `an editor follows light and dark`() throws {
    let look = Look()
    let tab = UUID()
    let host = NSHostingView(rootView: LookPlace(look: look, tab: tab))
    host.frame = NSRect(x: 0, y: 0, width: 40, height: 40)
    func shade() throws -> CGFloat {
      host.layoutSubtreeIfNeeded()
      let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: picture)
      let middle = try #require(picture.colorAt(x: 20, y: 20)?.usingColorSpace(.deviceGray))
      return middle.whiteComponent
    }
    #expect(try shade() < 0.2)
    look.scheme = .dark
    #expect(try shade() > 0.8)
  }

  @Test
  func `an editor that comes back is on, whatever went off in it meanwhile`() async throws {
    let look = Look()
    let page = SwitchPage(SwitchPlace(look: look))
    try await page.expectSwitches([true, true])

    look.shown = 1
    try await page.expectSwitches([true, true])
    look.scheme = .dark
    try await page.expectSwitches([true, true])
    look.editors[0].isPartOff = true
    try await page.expectSwitches([true, true])

    look.shown = 0
    try await page.expectSwitches([true, false])
  }

  @Test
  func `an editor is off while its page is`() async throws {
    let look = Look()
    let page = SwitchPage(CoveredPlace(look: look))
    try await page.expectSwitches([true, true])
    look.isPageOff = true
    try await page.expectSwitches([false, false])
    look.shown = 1
    try await page.expectSwitches([false, false])
    look.isPageOff = false
    try await page.expectSwitches([true, true])
    look.shown = 0
    try await page.expectSwitches([true, true])
  }

  @Test
  func `a key reaches the views of the editor in view alone`() async throws {
    let look = Look()
    let page = SwitchPage(SwitchPlace(look: look))
    for (shown, heard) in [(1, [0, 2]), (0, [2, 0])] {
      look.shown = shown
      try await page.expectSwitches([true, true])
      for editor in look.editors {
        editor.keysHeard = 0
      }
      try page.press(".", keyCode: 47)
      #expect(look.editors.map(\.keysHeard) == heard)
    }
  }

  @Test
  func `the first save leaves the editor alone`() async throws {
    let page = try await Page(requests: 1)
    let text = try page.bodyText()
    #expect(page.window.makeFirstResponder(text))
    page.store.send(.editor(.saveToCollectionButtonTapped))
    page.store.send(.requestSaved(sourceID: UUID(0), savedID: UUID(500), name: "Saved", spaceId: UUID(900)))
    page.store.send(.saveRequestFinished(didSave: true))
    #expect(page.store.editor?.id == UUID(500))
    try await page.settle()
    #expect(try page.bodyText() === text)
    #expect(page.window.firstResponder === text)
  }
}

@MainActor
@Observable
private final class Look {
  var scheme: ColorScheme = .light
  var shown = 0
  var isPageOff = false
  let editors: [Editor] = [Editor(), Editor()]

  @Observable
  final class Editor {
    var isPartOff = false
    @ObservationIgnored var keysHeard = 0
  }
}

private struct LookPlace: View {
  let look: Look
  let tab: UUID

  var body: some View {
    KeptRequestEditors(kept: [tab], shown: tab) { _ in
      Color.primary
    }
    .environment(\.colorScheme, look.scheme)
  }
}

private struct SwitchPlace: View {
  let look: Look

  var body: some View {
    KeptRequestEditors(kept: [UUID(0), UUID(1)], shown: UUID(look.shown)) { id in
      SwitchEditor(editor: look.editors[id == UUID(0) ? 0 : 1])
    }
    .environment(\.colorScheme, look.scheme)
  }
}

private struct CoveredPlace: View {
  let look: Look

  var body: some View {
    SwitchPlace(look: look)
      .disabled(look.isPageOff)
  }
}

private struct SwitchEditor: View {
  let editor: Look.Editor

  var body: some View {
    VStack {
      SwitchStandIn(editor: editor)
      Label()
      VStack {
        SwitchStandIn(editor: editor)
        Label()
      }
      .disabled(editor.isPartOff)
    }
  }

  private struct Label: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
      Color.primary.opacity(isEnabled ? 1 : colorScheme == .dark ? 0.4 : 0.3)
    }
  }
}

private struct SwitchStandIn: NSViewRepresentable {
  let editor: Look.Editor

  func makeNSView(context _: Context) -> SwitchView {
    SwitchView(editor: editor)
  }

  func updateNSView(_ view: SwitchView, context: Context) {
    view.isOn = context.environment.isEnabled
  }
}

private final class SwitchView: NSView {
  var isOn = false
  private let editor: Look.Editor

  init(editor: Look.Editor) {
    self.editor = editor
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isOn {
      editor.keysHeard += 1
    }
    return super.performKeyEquivalent(with: event)
  }

  static func all(in view: NSView) -> [SwitchView] {
    guard !view.isHidden else { return [] }
    return (view as? SwitchView).map { [$0] } ?? view.subviews.flatMap { all(in: $0) }
  }
}

@MainActor
private final class SwitchPage {
  private let host: NSView
  private let window: NSWindow

  init(_ place: some View) {
    host = NSHostingView(rootView: place)
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 200, height: 200),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func press(_ key: String, keyCode: UInt16) throws {
    _ = try window.performKeyEquivalent(with: .command(key, keyCode: keyCode, in: window))
  }

  func expectSwitches(_ wanted: [Bool], sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let end = ContinuousClock.now + .seconds(20)
    var switches = [Bool]()
    repeat {
      for _ in 0 ..< 5 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      switches = SwitchView.all(in: host).map(\.isOn)
    } while switches != wanted && ContinuousClock.now < end
    #expect(switches == wanted, sourceLocation: sourceLocation)
  }
}

extension NSEvent {
  @MainActor
  fileprivate static func command(_ key: String, keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key,
      charactersIgnoringModifiers: key,
      isARepeat: false,
      keyCode: keyCode,
    ))
  }
}

@MainActor
@Observable
private final class Cover {
  var isPageOff = false
}

private struct CoveredPage<Page: View>: View {
  let cover: Cover
  let page: Page

  var body: some View {
    page.disabled(cover.isPageOff)
  }
}

@MainActor
private final class Page {
  static let text = (0 ..< 200).map { "line \($0)" }.joined(separator: "\n")

  let store: StoreOf<RequestWindowFeature>
  let window: NSWindow
  let search: NSTextField = .init(string: "search")
  let cover: Cover = .init()
  var actions: [RequestWindowFeature.Action] {
    get { log.actions }
    set { log.actions = newValue }
  }

  private final class Log {
    var actions: [RequestWindowFeature.Action] = []
  }

  private let log: Log = .init()

  init(requests: Int, saved: Bool = false) async throws {
    _ = NSApplication.shared
    let database = try DatabaseQueue()
    store = Store(initialState: RequestWindowFeature.State()) { [log] in
      Reduce { _, action in
        log.actions.append(action)
        return .none
      }
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 640),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let view = RequestWindowView(
      store: store,
      place: .collections(openInNewWindow: {
      }),
    ) { _ in
      EmptyView()
    } saveLocation: {
      EmptyView()
    }
    window.contentView = NSHostingView(rootView: CoveredPage(cover: cover, page: view))
    search.frame = NSRect(x: 0, y: 0, width: 80, height: 20)
    window.contentView?.addSubview(search)
    for index in 0 ..< requests {
      store.send(.open(RepeatableRequest(
        id: UUID(index),
        source: saved ? .saved(UUID(index)) : .transaction,
        name: "Request \(index)",
        method: "POST",
        urlString: "https://example.com/\(index)",
        body: Data(Self.text.utf8),
      )))
      store.send(.keepRequest(UUID(index)))
      store.send(.editor(.binding(.set(\.selectedSection, .body))))
    }
    window.orderFrontRegardless()
    try await show(0)
  }

  isolated deinit {
    window.orderOut(nil)
  }

  var tabs: [UUID] {
    store.tabs.map(\.id)
  }

  var bodies: [String] {
    store.tabs.map(\.editor.bodyString)
  }

  var addresses: [String] {
    store.tabs.map(\.editor.urlString)
  }

  func show(_ index: Int) async throws {
    store.send(.selectTab(tabs[index]))
    try await until("request \(index) shows") { addressField?.stringValue == store.tabs[index].editor.urlString }
  }

  var editors: [NSView] {
    views(NSView.self, includingHidden: true).filter { "\(type(of: $0))".hasPrefix("KeptEditorHost") }
  }

  func bodyText() throws -> NSTextView {
    try #require(views(NSTextView.self).first { $0.isEditable && !$0.isFieldEditor })
  }

  func address() throws -> NSTextField {
    try #require(addressField)
  }

  var hasDialog: Bool {
    guard let content = window.contentView, let views = content.superview?.subviews else { return false }
    return views.contains { $0 !== content && $0.frame == content.frame }
  }

  private var addressField: NSTextField? {
    views(NSTextField.self).first { $0.accessibilityIdentifier() == "editRepeatURL" }
  }

  private func views<Kind: NSView>(_: Kind.Type, includingHidden: Bool = false) -> [Kind] {
    var waiting = [window.contentView].compactMap(\.self)
    var found = [Kind]()
    while let view = waiting.popLast() {
      if view.isHidden, !includingHidden {
        continue
      }
      if let view = view as? Kind {
        found.append(view)
      }
      waiting += view.subviews
    }
    return found
  }

  func elements(_ identifier: String) -> [String] {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    window.contentView?.layoutSubtreeIfNeeded()
    var found = [String]()
    func value(_ name: String, of element: NSObject) -> Any? {
      element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
    }
    func collect(_ element: NSObject) {
      let named = (element as? NSCell)?.controlView ?? element
      if value("accessibilityIdentifier", of: named) as? String == identifier {
        found.append(value("accessibilityValue", of: element) as? String ?? "")
      }
      (value("accessibilityChildren", of: element) as? [NSObject])?.forEach(collect)
    }
    window.contentView.map(collect)
    return found
  }

  func write(_ text: String, into view: NSTextView, at location: Int = 0) throws {
    if !view.isFieldEditor {
      #expect(window.makeFirstResponder(view))
    }
    view.setSelectedRange(NSRange(location: location, length: 0))
    view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    view.breakUndoCoalescing()
  }

  func undo() {
    window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
  }

  var canUndo: Bool {
    let item = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    var responder = window.firstResponder
    while let next = responder, !next.responds(to: Selector(("undo:"))) {
      responder = next.nextResponder
    }
    return (responder as? any NSMenuItemValidation)?.validateMenuItem(item) ?? false
  }

  func press(_ key: String, keyCode: UInt16) throws {
    let event = try NSEvent.command(key, keyCode: keyCode, in: window)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.performKeyEquivalent(with: event))
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }

  func settle() async throws {
    for _ in 0 ..< 10 {
      try await Task.sleep(for: .milliseconds(10))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }
}
