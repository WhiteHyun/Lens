import AppFeature
import Foundation
import LensDatabase
import LensPersistence
import SwiftUI
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct ChatActivityTests {
  private let space: UUID = .init()

  private func settle(_ chat: TrafficChat) async throws {
    for _ in 0 ..< 2000 where chat.busy {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(!chat.busy)
  }

  @Test
  func `an answer from the measurements reads the capture and then writes`() async throws {
    let chat = TrafficChat()
    var seen = [ChatStep?]()
    chat.draft = "Which error?"
    chat.send(space: space, read: { [weak chat] _ in
      seen.append(chat?.step)
      return ChatMeasurements(local: TrafficAnalysis([]), attached: false)
    }, respond: { [weak chat] _ in
      seen.append(chat?.step)
      return TrafficChatReply(intent: .answer, answer: "None")
    })
    #expect(chat.step == nil)
    try await settle(chat)
    #expect(seen == [.reading(nil), .writing])
  }

  @Test
  func `a question for traffic searches, and begins without the last answer's steps`() async throws {
    let chat = TrafficChat()
    chat.draft = "Which error?"
    chat.send(
      space: space,
      read: { _ in ChatMeasurements(local: TrafficAnalysis([]), attached: false) },
      respond: { _ in TrafficChatReply(intent: .answer, answer: "None") },
    )
    try await settle(chat)
    var seen: ChatStep?
    chat.draft = "Find requests with orderId in the response"
    chat.send(space: space, read: { _ in nil }, find: { [weak chat] _, _ in
      seen = chat?.step
      return .unanswered
    })
    #expect(chat.step == nil)
    try await settle(chat)
    #expect(seen == .searching)
  }

  @Test
  func `a question for text in the attached request reads that one`() async throws {
    let chat = TrafficChat()
    chat.attachment = try ChatAttachment(HttpTransaction(
      sequenceNumber: 7,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    ))
    var seen: ChatStep?
    chat.draft = "Find requests with orderId in the response"
    chat.send(space: space, read: { _ in nil }, find: { [weak chat] _, _ in
      seen = chat?.step
      return .unanswered
    })
    try await settle(chat)
    #expect(seen == .reading(7))
  }

  @Test
  func `an approved action is what runs`() async throws {
    let chat = TrafficChat()
    chat.request(.pauseCapture, space: space)
    var seen: ChatStep?
    try chat.approve(#require(chat.pending).id) { [weak chat] _ in
      seen = chat?.step
      return ChatOutcome(text: "Paused", succeeded: true)
    }
    try await settle(chat)
    #expect(seen == .running)
    #expect(chat.messages.last?.work == nil)
  }

  @Test
  func `only an answer that took a second or more says so`() {
    #expect(ChatWork(steps: [.searching], time: .milliseconds(999)) == nil)
    #expect(ChatWork(steps: [], time: .seconds(3)) == nil)
    #expect(ChatWork(steps: [.reading(7), .writing], time: .seconds(1))?.steps == [.reading(7), .writing])
  }

  @Test
  func `an answer keeps what it took`() async throws {
    let chat = TrafficChat()
    chat.draft = "Which error?"
    chat.send(space: space, read: { _ in
      try? await Task.sleep(for: .milliseconds(1050))
      return ChatMeasurements(local: TrafficAnalysis([]), attached: false)
    }, respond: { _ in TrafficChatReply(intent: .answer, answer: "None") })
    try await settle(chat)
    let work = try #require(chat.messages.last?.work)
    #expect(work.steps == [.reading(nil), .writing])
    #expect(work.time >= .milliseconds(1050))
    #expect(chat.messages.first?.work == nil)
  }

  @Test
  func `an answer that the model failed to write doesn't say that it was written`() async throws {
    let chat = TrafficChat()
    chat.draft = "Which error?"
    chat.send(space: space, read: { _ in
      try? await Task.sleep(for: .milliseconds(1050))
      return ChatMeasurements(local: TrafficAnalysis([]), attached: false)
    }, respond: { _ in throw CancellationError() })
    try await settle(chat)
    #expect(chat.messages.last?.work?.steps == [.reading(nil)])
  }
}

@MainActor
struct ChatTranscriptTests {
  private let space: UUID = .init()

  private func filledPage(_ chat: TrafficChat) async throws -> BackgroundPage {
    let page = try await BackgroundPage(
      TrafficChatPane(chat: chat).environment(AppState()),
      size: CGSize(width: 420, height: 600),
    )
    for number in 1 ... 6 {
      ask("Question \(number)", in: chat)
      try await Task.sleep(for: .milliseconds(60))
    }
    return page
  }

  private func ask(_ question: String, in chat: TrafficChat, reading: Duration = .zero, reply: ChatIntent = .answer) {
    chat.draft = question
    chat.send(space: space, read: { _ in
      try? await Task.sleep(for: reading)
      return ChatMeasurements(local: TrafficAnalysis([]), attached: false)
    }, respond: { _ in
      TrafficChatReply(intent: reply, answer: "An answer of some words, which take a line or two in the chat.")
    })
  }

  @Test(arguments: [Duration.zero, .milliseconds(100), .milliseconds(800)])
  func `the question stays in sight over a card, whenever that comes`(after time: Duration) async throws {
    let chat = TrafficChat()
    let page = try await filledPage(chat)
    ask("Pause it", in: chat, reading: time, reply: .pauseCapture)
    try await Task.sleep(for: time + .milliseconds(1800))
    #expect(chat.pending != nil)
    #expect(try abs(#require(page.restBelow)) < 1)

    chat.decline()
    try await Task.sleep(for: .milliseconds(1500))
    #expect(try abs(#require(page.restBelow)) < 1)
  }

  @Test
  func `the steps of the last answer open under the line that was clicked`() async throws {
    let chat = TrafficChat()
    let page = try await filledPage(chat)
    ask("Which error?", in: chat, reading: .milliseconds(1050))
    try await Task.sleep(for: .milliseconds(2600))
    let line = try page.place(of: "chatWork")
    try page.press("chatWork")
    try await Task.sleep(for: .milliseconds(600))
    #expect(try abs(page.place(of: "chatWork").minY - line.minY) < 1)
    #expect(try #require(page.restBelow) > 20)
  }
}

@MainActor
struct ChatFlightTests {
  private let field: CGRect = .init(x: 40, y: 600, width: 300, height: 20)
  private let place: CGRect = .init(x: 200, y: 60, width: 180, height: 36)

  @Test
  func `a question goes from the field to its bubble, wherever that goes meanwhile`() {
    let flight = ChatFlight()
    let question = TrafficChat.Message(text: "Which error?", isUser: true)
    let now = ContinuousClock.now
    flight.field = field
    flight.begin(question, at: now)
    flight.bubbleMoved(UUID(), to: .zero, at: now)
    #expect(flight.start == field)
    #expect(flight.end == nil)

    flight.bubbleMoved(question.id, to: place, at: now)
    #expect(flight.end == place)
    flight.bubbleMoved(question.id, to: place.offsetBy(dx: 0, dy: -20), at: now.advanced(by: .seconds(1)))
    #expect(flight.end == place.offsetBy(dx: 0, dy: -20))
    flight.land(question.id)
    #expect(flight.question == nil)
  }

  @Test
  func `a bubble that comes into view late is just there`() {
    let flight = ChatFlight()
    let question = TrafficChat.Message(text: "Which error?", isUser: true)
    let now = ContinuousClock.now
    flight.begin(question, at: now)
    flight.bubbleMoved(question.id, to: place, at: now.advanced(by: .seconds(2)))
    #expect(flight.question == nil)
    #expect(flight.end == nil)
  }

  @Test
  func `the question before doesn't end the flight of the next one`() {
    let flight = ChatFlight()
    let first = TrafficChat.Message(text: "One", isUser: true)
    let second = TrafficChat.Message(text: "Two", isUser: true)
    flight.begin(first)
    flight.begin(second)
    flight.land(first.id)
    #expect(flight.question?.id == second.id)
    flight.land()
    #expect(flight.question == nil)
  }
}
