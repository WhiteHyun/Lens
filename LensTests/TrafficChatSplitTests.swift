import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Lens

@MainActor
@Suite(.serialized)
struct TrafficChatSplitTests {
  @Test
  func `the chat is as wide as its edge is let go, kept once, and the double-click forgets it`() async throws {
    let page = try await Page()
    defer { page.close() }
    #expect(page.chat == 456)
    #expect(page.workspace == 734)

    try await page.press()
    page.drag(by: -60)
    try await page.wait { $0.chat == 516 }
    #expect(page.keptWidth == nil)
    page.release(at: -60)
    try await page.wait { $0.keptWidth == 516 }
    #expect(page.chat == 516)

    try await page.doubleClick()
    try await page.wait { $0.chat == 456 }
    #expect(page.keptWidth == 0)
  }

  @Test
  func `dragged small the chat is out of the way at once, and minimized once it is let go`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: 200)
    try await page.wait { $0.chat == 320 }
    page.drag(by: 300)
    try await page.wait { $0.workspace == 1200 }
    page.drag(by: 340)
    #expect(page.minimized == 0)
    #expect(page.isPresented)
    page.release(at: 340)
    try await page.wait { $0.minimized == 1 }
    try await page.settle()
    #expect(page.minimized == 1)

    #expect(page.keptWidth == nil)
    page.open()
    try await page.wait { $0.chat == 456 }
  }

  @Test
  func `the same movement brings the chat back, and Esc takes the drag back`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: 320)
    try await page.wait { $0.workspace == 1200 }
    page.drag(by: 100)
    try await page.wait { $0.chat == 356 && $0.workspace == 834 }
    page.drag(by: 330)
    try await page.wait { $0.workspace == 1200 }
    page.pressEscape()
    try await page.wait { $0.chat == 456 && $0.workspace == 734 }
    page.release(at: 330)
    try await page.settle()
    #expect(page.minimized == 0)
    #expect(page.keptWidth == nil)
  }

  @Test
  func `a fling that is past the end with its first movement minimizes the chat too`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: 420)
    page.release(at: 420)
    try await page.wait { $0.minimized == 1 }
    #expect(page.keptWidth == nil)
  }

  @Test
  func `on the other side the edge goes the other way`() async throws {
    let page = try await Page(isSwapped: true)
    defer { page.close() }
    #expect(page.chat == 456)

    try await page.press()
    page.drag(by: 60)
    try await page.wait { $0.chat == 516 }
    page.drag(by: -320)
    try await page.wait { $0.workspace == 1200 }
    page.release(at: -320)
    try await page.wait { $0.minimized == 1 }
  }

  @Test
  func `a pane dragged by its grip changes places, told once it is let go`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.pressGrip(of: .chat)
    page.drag(by: -400)
    try await page.wait { $0.chatPlace == 0 && $0.workspacePlace == 466 }
    #expect(page.orders.isEmpty)
    #expect(page.chat == 456)
    page.release(at: -400)
    #expect(page.orders == [true])

    try await page.pressGrip(of: .workspace)
    page.drag(by: -300)
    try await page.wait { $0.workspacePlace == 0 }
    page.release(at: -300)
    #expect(page.orders == [true, false])
    try await page.pressGrip(of: .chat)
    page.release(at: 0)
    #expect(page.clicks == 1)
  }

  @Test
  func `Esc puts a dragged pane back, and the order is what it was`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.pressGrip(of: .chat)
    page.drag(by: -400)
    try await page.wait { $0.chatPlace == 0 }
    page.pressEscape()
    try await page.wait { $0.chatPlace == 744 && $0.workspacePlace == 0 }
    page.release(at: -400)
    try await page.settle()
    #expect(page.orders.isEmpty)
    #expect(page.clicks == 0)
    #expect(page.chatPlace == 744)
  }

  @Test
  func `a drag keeps the keyboard where it is and evaluates nothing in the panes`() async throws {
    let page = try await Page(reducesMotion: false)
    defer { page.close() }
    let motion = try #require(page.motion)

    for pane in [ChatPane.chat, .workspace] {
      page.giveKeyboard(to: .workspace)
      try await page.pressGrip(of: pane)
      page.drag(by: 20)
      try await page.settle()
      #expect(motion.held == pane)
      let evaluated = page.evaluated
      for step in 1 ... 20 {
        page.drag(by: 20 + CGFloat(step))
        motion.advance(by: 1 / 120)
        page.draw()
      }
      #expect(motion.pose(of: pane).lift > 0.9)
      #expect(page.evaluated == evaluated)
      page.release(at: 40)
      try await page.settle()
      #expect(page.hasKeyboard(.workspace))
      #expect(!motion.isUnderWay)
    }
  }
}

@MainActor
private final class Page {
  @Observable
  final class Model {
    var isPresented = true
    var isSwapped = false
    @ObservationIgnored var orders: [Bool] = []
    @ObservationIgnored var clicks = 0
    @ObservationIgnored var motion: ChatPaneMotion?
    @ObservationIgnored var evaluated = 0
    @ObservationIgnored var chatPlace: CGFloat = 0
    @ObservationIgnored var workspacePlace: CGFloat = 0
    @ObservationIgnored var minimized = 0
    @ObservationIgnored var chat: CGFloat = 0
    @ObservationIgnored var workspace: CGFloat = 0
  }

  private static let size: CGSize = .init(width: 1200, height: 700)

  private let model: Model = .init()
  private let suite: String = "TrafficChatSplitTests.\(UUID())"
  private let defaults: UserDefaults
  private let window: NSWindow
  private var pressed: CGFloat = 0
  private var height: CGFloat = 350

  init(isSwapped: Bool = false, reducesMotion: Bool = true) async throws {
    model.isSwapped = isSwapped
    defaults = try #require(UserDefaults(suiteName: suite))
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Content(model: model, reducesMotion: reducesMotion)
      .defaultAppStorage(defaults)
      .frame(width: Self.size.width, height: Self.size.height))
    window.orderFrontRegardless()
    try await wait { $0.chat > 0 && $0.workspace > 0 }
  }

  func close() {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  var chat: CGFloat {
    layOut()
    return model.chat
  }

  var workspace: CGFloat {
    layOut()
    return model.workspace
  }

  var chatPlace: CGFloat {
    layOut()
    return model.chatPlace
  }

  var workspacePlace: CGFloat {
    layOut()
    return model.workspacePlace
  }

  var orders: [Bool] {
    model.orders
  }

  var clicks: Int {
    model.clicks
  }

  var motion: ChatPaneMotion? {
    model.motion
  }

  var evaluated: Int {
    model.evaluated
  }

  func hasKeyboard(_ pane: ChatPane) -> Bool {
    window.firstResponder === field(of: pane)
  }

  func giveKeyboard(to pane: ChatPane) {
    window.makeFirstResponder(field(of: pane))
  }

  private func field(of pane: ChatPane) -> NSView? {
    func field(in view: NSView?) -> NSView? {
      (view as? FieldView)?.pane == pane ? view : view?.subviews.lazy.compactMap(field).first
    }
    return field(in: window.contentView)
  }

  var minimized: Int {
    model.minimized
  }

  var isPresented: Bool {
    model.isPresented
  }

  var keptWidth: Double? {
    defaults.object(forKey: "trafficChat.width") as? Double
  }

  func open() {
    model.isPresented = true
  }

  func draw() {
    layOut()
    window.displayIfNeeded()
  }

  private func layOut() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func settle() async throws {
    for _ in 0 ..< 3 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func wait(until isTrue: (Page) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      if isTrue(self) {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(
      "chat \(chat), workspace \(workspace), minimized \(minimized), kept \(keptWidth.map { "\($0)" } ?? "nothing")",
      sourceLocation: sourceLocation,
    )
  }

  private var edge: CGFloat {
    let gap = MainWindow.panelGap / 2
    return model.isSwapped ? chat + gap : Self.size.width - chat - gap
  }

  func press() async throws {
    try await settle()
    height = Self.size.height / 2
    pressed = edge
    send(.leftMouseDown, at: pressed)
  }

  func pressGrip(of pane: ChatPane) async throws {
    try await settle()
    height = Self.size.height - 14
    pressed = (pane == .chat ? chatPlace : workspacePlace) + 10
    send(.leftMouseDown, at: pressed)
  }

  func drag(by distance: CGFloat) {
    send(.leftMouseDragged, at: pressed + distance)
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: pressed + distance)
  }

  func doubleClick() async throws {
    try await settle()
    let place = edge
    for click in 1 ... 2 {
      send(.leftMouseDown, at: place, clicks: click)
      send(.leftMouseUp, at: place, clicks: click)
    }
  }

  func pressEscape() {
    deliver(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\u{1b}",
      charactersIgnoringModifiers: "\u{1b}",
      isARepeat: false,
      keyCode: 53,
    ))
  }

  private func send(_ type: NSEvent.EventType, at place: CGFloat, clicks: Int = 1) {
    deliver(NSEvent.mouseEvent(
      with: type,
      location: CGPoint(x: place, y: height),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clicks,
      pressure: 1,
    ))
  }

  private func deliver(_ event: NSEvent?) {
    guard let event else { return }
    NSApp.postEvent(event, atStart: false)
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    layOut()
  }

  private struct Content: View {
    let model: Model
    let reducesMotion: Bool

    var body: some View {
      TrafficChatSplit(
        isPresented: model.isPresented,
        swapped: model.isSwapped,
        reorder: reorder,
        minimize: minimize,
      ) {
        Pane(model: model)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.workspace = $0 }
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { model.workspacePlace = $0 }
      } chat: {
        Pane(model: model)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.chat = $0 }
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { model.chatPlace = $0 }
      }
      .environment(\._accessibilityReduceMotion, reducesMotion)
    }

    private func reorder(_ isSwapped: Bool) {
      model.orders.append(isSwapped)
      model.isSwapped = isSwapped
    }

    private func minimize() {
      model.minimized += 1
      model.isPresented = false
    }
  }

  private struct Pane: View {
    let model: Model
    @Environment(\.chatPaneHold) private var hold

    var body: some View {
      let _ = model.evaluated += 1
      if let hold {
        Field(pane: hold.pane)
          .overlay(alignment: .topLeading) {
            ChatPaneGripArea(hold: hold) { model.clicks += 1 }
              .frame(width: 20, height: 28)
          }
          .onAppear { model.motion = hold.motion }
      }
    }
  }

  private struct Field: NSViewRepresentable {
    let pane: ChatPane

    func makeNSView(context _: Context) -> FieldView {
      FieldView(pane: pane)
    }

    func updateNSView(_: FieldView, context _: Context) {
    }
  }

  private final class FieldView: NSView {
    let pane: ChatPane

    init(pane: ChatPane) {
      self.pane = pane
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool {
      true
    }
  }
}
