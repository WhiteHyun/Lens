import AppKit
import CustomDump
import DesignTokens
import ProxyEngine
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import BreakpointInterceptUI

@MainActor
struct BreakpointQueueActionBarTests {
  @MainActor
  private final class Answers {
    var all: [BreakpointQueueAnswer] = []
  }

  private struct ChatField: View {
    @State private var message = ""

    var body: some View {
      TextField(text: $message, axis: .vertical) { Text(verbatim: "Message") }
        .lineLimit(1 ... 4)
    }
  }

  private enum Chat {
    case field
    case card
  }

  @MainActor
  private struct Bar {
    private static let size: NSSize = .init(width: 480, height: 48)

    let interception: BreakpointInterception
    let editorStore: BreakpointQueueEditorStore = .init()
    let window: TestWindow
    private let answered: Answers = .init()

    init(listedCount: Int = 1, isEnabled: Bool = true, chat: Chat? = nil) async throws {
      let interception = BreakpointInterception(
        id: UUID(),
        transactionId: UUID(),
        phase: .request,
        matchedRule: BreakpointRule(name: "test"),
        method: "GET",
        url: "https://api.example.com/search?q=1%2B1&flag",
        headers: [("Host", "api.example.com")],
        body: nil,
        statusCode: nil,
        statusMessage: nil,
        requestHeaders: nil,
        requestBody: nil,
      )
      self.interception = interception
      window = try await TestWindow(Self.size) { [editorStore, answered] in
        HStack(spacing: 0) {
          switch chat {
          case .field:
            ChatField().frame(width: 100)

          case .card:
            Color.clear.frame(width: 100)
              .standsInForMessageField(takesKeyboard: true, requests: 0) { _ in }

          case nil:
            EmptyView()
          }
          BreakpointQueueActionBar(
            interception: interception,
            editorStore: editorStore,
            listedCount: listedCount,
            answer: { answered.all.append($0) },
          )
          .disabled(!isEnabled)
        }
      }
    }

    var answers: [BreakpointQueueAnswer] {
      answered.all
    }

    func clickResume() throws {
      try window.click(NSPoint(x: Self.size.width - AppLayout.Padding.md - 12, y: Self.size.height / 2))
    }
  }

  @Test
  func `Return and ⌘↩ resume`() async throws {
    let bar = try await Bar()
    try await bar.window.pressReturn()
    try await bar.window.pressReturn(.command)
    #expect(bar.answers == [.resume, .resume])
  }

  @Test
  func `⌥⌘↩ resumes the original once there are edits to leave out`() async throws {
    let bar = try await Bar()
    try await bar.window.pressReturn([.command, .option])
    #expect(bar.answers.isEmpty)

    bar.editorStore.requestState(for: bar.interception).method = "PUT"
    try await bar.window.settle()
    try await bar.window.pressReturn([.command, .option])
    #expect(bar.answers == [.resumeOriginal])
  }

  @Test(arguments: [
    (held: .option, listedCount: 3, answer: BreakpointQueueAnswer.resumeAll),
    (held: .option, listedCount: 1, answer: .resume),
    (held: [.option, .command], listedCount: 3, answer: .resume),
    (held: [], listedCount: 3, answer: .resume),
  ] as [(NSEvent.ModifierFlags, Int, BreakpointQueueAnswer)])
  func `Resume is Resume All while ⌥ is held and several are listed`(
    held: NSEvent.ModifierFlags,
    listedCount: Int,
    answer: BreakpointQueueAnswer,
  ) async throws {
    let bar = try await Bar(listedCount: listedCount)
    try await bar.window.hold(held)
    try bar.clickResume()
    #expect(bar.answers == [answer])

    try await bar.window.hold([])
    try bar.clickResume()
    #expect(bar.answers == [answer, .resume])
  }

  @Test
  func `with several listed, Resume's tooltip says how to resume them all`() {
    func tooltip(_ listedCount: Int, isEdited: Bool = false, resumesAll: Bool = false) -> String {
      BreakpointQueueActionBar.resumeTooltip(isEdited: isEdited, listedCount: listedCount, resumesAll: resumesAll)
    }
    expectNoDifference(tooltip(1), "Resume as it was held")
    expectNoDifference(tooltip(1, isEdited: true), "Resume with edited values")
    expectNoDifference(tooltip(5), "Resume as it was held\nHold ⌥ to resume all 5")
    expectNoDifference(tooltip(5, isEdited: true), "Resume with edited values\nHold ⌥ to resume all 5")
    expectNoDifference(tooltip(5, resumesAll: true), "Resume everything listed, each with its own edits")
  }

  @Test
  func `⌥↩ does what the button says`() async throws {
    let several = try await Bar(listedCount: 3)
    try await several.window.pressReturn(.option)
    #expect(several.answers == [.resumeAll])

    let one = try await Bar(listedCount: 1)
    try await one.window.pressReturn(.option)
    #expect(one.answers == [.resume])
  }

  @Test
  func `no key answers while the page is under something else`() async throws {
    let bar = try await Bar(listedCount: 3, isEnabled: false)
    try await bar.window.pressReturn()
    try await bar.window.pressReturn(.command)
    try await bar.window.pressReturn(.option)
    #expect(bar.answers.isEmpty)
  }

  @Test
  func `no key answers while a message is written, but a click does`() async throws {
    let bar = try await Bar(listedCount: 3, chat: .field)
    bar.editorStore.requestState(for: bar.interception).method = "PUT"
    let field = try #require(bar.window.view(NSTextField.self) { $0.isEditable })
    bar.window.window.makeFirstResponder(field)
    try await bar.window.pressReturn(.option)
    try await bar.window.pressReturn(.command)
    try await bar.window.pressReturn([.command, .option])
    #expect(bar.answers.isEmpty)
    #expect(field.currentEditor()?.string == "\n")

    try await bar.window.hold([])
    try bar.clickResume()
    #expect(bar.answers == [.resume])
  }

  @Test
  func `no key answers while a card has the message's place, but a click does`() async throws {
    let bar = try await Bar(listedCount: 3, chat: .card)
    bar.editorStore.requestState(for: bar.interception).method = "PUT"
    try await bar.window.settle()
    #expect(bar.window.window.firstResponder is MessageStandInView)
    try await bar.window.pressReturn()
    try await bar.window.pressReturn(.option)
    try await bar.window.pressReturn(.command)
    try await bar.window.pressReturn([.command, .option])
    #expect(bar.answers.isEmpty)

    try await bar.window.hold([])
    try bar.clickResume()
    #expect(bar.answers == [.resume])
  }
}

@MainActor
struct AnswerPressesTests {
  private func key(at time: TimeInterval, isRepeat: Bool = false) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: time,
      windowNumber: 0,
      context: nil,
      characters: "\r",
      charactersIgnoringModifiers: "\r",
      isARepeat: isRepeat,
      keyCode: 36,
    ))
  }

  private func click(at time: TimeInterval) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: .zero,
      modifierFlags: [],
      timestamp: time,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 0,
    ))
  }

  private func answers(to events: [NSEvent?]) -> [Bool] {
    var presses = AnswerPresses()
    return events.map { presses.isAnswer($0) }
  }

  @Test
  func `each press of a key answers, however fast, and holding it doesn't`() throws {
    let events = try [key(at: 1), key(at: 1.03, isRepeat: true), key(at: 1.06)]
    #expect(answers(to: events) == [true, false, true])
  }

  @Test
  func `a double-click answers once, and the next click again`() throws {
    let events = try [click(at: 1), click(at: 1.2), click(at: 1.5)]
    #expect(answers(to: events) == [true, false, true])
  }

  @Test
  func `VoiceOver's presses answer`() throws {
    let last = try click(at: 1)
    #expect(answers(to: [nil, last, last]) == [true, true, true])
  }
}
