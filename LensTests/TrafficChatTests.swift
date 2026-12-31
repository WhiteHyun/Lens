import AppFeature
import BreakpointQueueFeature
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import RulesClient
import SpaceAccessClient
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import Lens
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficChatTests {
  private let space: UUID = .init()

  private func sample(_ number: Int = 7, code: Int = 503) throws -> HttpTransaction {
    let row = try HttpTransaction(
      sequenceNumber: number,
      method: "GET",
      url: #require(URL(string: "https://private.example/path?secret")),
      host: "private.example",
      requestHeaders: [("Authorization", "Bearer secret")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    row.statusCode = code
    row.responseBody = Data("secret".utf8)
    row.completionTime = row.startTime.addingTimeInterval(0.12)
    return row
  }

  private func makeApp(spaceAccess: SpaceAccessClient = .personal) throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence, spaceAccess: spaceAccess)
  }

  private func settle(_ chat: TrafficChat) async throws {
    for _ in 0 ..< 2000 where chat.busy {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(!chat.busy)
  }

  @Test
  func `conversation survives minimizing, includes recent messages and uses fresh counts`() async throws {
    let chat = TrafficChat()
    let row = try sample()
    let snapshot = ChatMeasurements(local: TrafficAnalysis([row]), attached: true)
    chat.attachment = ChatAttachment(row)
    chat.draft = "Which error?"
    chat.send(space: space, read: { target in
      #expect(target?.id == row.id)
      return snapshot
    }, respond: { prompt in
      #expect(!prompt.contains("secret"))
      #expect(!prompt.contains("private.example"))
      #expect(!prompt.contains(row.id.uuidString))
      return TrafficChatReply(intent: .answer, answer: "HTTP 503")
    })
    try await settle(chat)
    chat.draft = "Which header?"
    chat.isPresented = true
    chat.isPresented = false
    chat.isPresented = true
    chat.attachment = nil
    chat.send(space: space, read: { _ in ChatMeasurements(local: TrafficAnalysis([]), attached: false) }, respond: { prompt in
      #expect(prompt.contains("Which error?"))
      #expect(prompt.contains("HTTP 503"))
      #expect(prompt.contains("Which header?"))
      #expect(prompt.contains("Finished requests: 0"))
      return TrafficChatReply(intent: .answer, answer: "Retry-After")
    })
    try await settle(chat)
    #expect(chat.messages.count == 4)
    #expect(chat.messages.first?.requestNumber == row.sequenceNumber)
    #expect(chat.messages.last?.text == "Retry-After")
    chat.reset()
    #expect(chat.messages.isEmpty)
  }

  @Test
  func `summary only passes numeric observations even when the MCP response contains captured text`() throws {
    let json = #"{"totals":{"count":3,"errors":2,"p95_ms":42,"latest_id":"secret"},"groups":[{"key":"503","count":2},{"key":"secret","count":1}],"n_plus_one_runs":[{"path":"secret"}]}"#
    let result = try #require(ChatMeasurements(summary: ToolResult(texts: [json])))
    #expect(result.details.contains("503 × 2"))
    #expect(!result.details.contains("secret"))
    #expect(result.counts.contains("42 ms"))
    #expect(ChatMeasurements(summary: .error(json)) == nil)
  }

  @Test
  func `a tool suggestion never runs automatically, and approval is single use`() async throws {
    let chat = TrafficChat()
    chat.draft = "Pause capture"
    chat.send(space: space, read: { _ in ChatMeasurements(local: TrafficAnalysis([]), attached: false) }, respond: { _ in
      TrafficChatReply(intent: .pauseCapture, answer: "I already did this")
    })
    try await settle(chat)
    let proposal = try #require(chat.pending)
    #expect(chat.messages.count == 1)
    #expect(proposal.change == .setCapturePaused(true))
    chat.decline()
    chat.request(.resumeCapture, space: space)
    let second = try #require(chat.pending)
    var calls = 0
    let run: TrafficChat.Execute = { proposal in
      calls += 1
      #expect(proposal.change == .setCapturePaused(false))
      return ChatOutcome(text: "resumed", succeeded: true)
    }
    chat.approve(proposal.id, execute: run)
    #expect(chat.pending?.id == second.id)
    chat.approve(second.id, execute: run)
    chat.approve(second.id, execute: run)
    try await settle(chat)
    #expect(calls == 1)
    #expect(chat.messages.last?.text == "resumed")
  }

  @Test
  func `reset cancels late replies and missing attachments cannot broaden the scope`() async throws {
    let chat = TrafficChat()
    chat.draft = "test"
    chat.send(space: space, read: { _ in
      try? await Task.sleep(for: .milliseconds(20))
      return ChatMeasurements(local: TrafficAnalysis([]), attached: false)
    }, respond: { _ in TrafficChatReply(intent: .pauseCapture, answer: "late") })
    chat.reset()
    try await Task.sleep(for: .milliseconds(40))
    #expect(chat.pending == nil)
    #expect(chat.messages.isEmpty)
    chat.attachment = try ChatAttachment(sample())
    chat.draft = "check this"
    chat.send(space: space, read: { _ in nil }, respond: { _ in
      Issue.record("Should not fall back to all traffic")
      throw CancellationError()
    })
    try await settle(chat)
    #expect(chat.attachment == nil)
    #expect(chat.pending == nil)
  }

  @Test
  func `an attached request stays attached under another number`() throws {
    let row = try sample()
    let attachment = ChatAttachment(row)
    row.sequenceNumber += 312
    #expect(attachment.matches(row))
    #expect(try !attachment.matches(sample()))
  }

  @Test
  func `mock is bound to the attached ID`() throws {
    let chat = TrafficChat()
    chat.request(.mockOnce, space: space)
    #expect(chat.pending == nil)
    let target = try ChatAttachment(sample())
    chat.attachment = target
    chat.request(.mockOnce, space: space)
    let action = try #require(chat.pending)
    chat.attachment = try ChatAttachment(sample(9))
    #expect(action.change == .mockOnce(transaction: target.id))
  }

  @Test
  func `an approved action runs while AI clients have no access or may only read`() async throws {
    let app = try makeApp()
    let mcp = try ChatMCP(app: app)
    defer { mcp.close() }
    let store = app.coordinator.trafficStore
    let execute: TrafficChat.Execute = {
      await $0.execute(in: space, mcp: mcp.controller, store: store)
    }
    let chat = app.trafficChat
    chat.request(.pauseCapture, space: space)
    let action = try #require(chat.pending)
    _ = await action.execute(in: UUID(), mcp: mcp.controller, store: store)
    #expect(!store.isPaused)
    #expect(mcp.controller.activity.entries.isEmpty)
    chat.approve(action.id, execute: execute)
    try await settle(chat)
    #expect(store.isPaused)
    #expect(chat.messages.last?.outcome?.succeeded == true)
    #expect(mcp.controller.activity.entries.map(\.client) == ["Lens Chat"])

    mcp.controller.isEnabled = true
    chat.request(.resumeCapture, space: space)
    try chat.approve(#require(chat.pending).id, execute: execute)
    try await settle(chat)
    #expect(!store.isPaused)
    #expect(mcp.controller.activity.entries.count == 2)
    #expect(mcp.controller.access == .coreReadOnly)
  }

  @Test
  func `nothing runs until a person approves it, whatever the model answers`() async throws {
    let app = try makeApp()
    let mcp = try ChatMCP(app: app, on: ChatMCP.switches)
    defer { mcp.close() }
    let id = try await capture(in: app)
    let store = app.coordinator.trafficStore
    let engine = app.coordinator.breakpointEngine
    let wasArmed = engine.isArmed
    let chat = TrafficChat()
    chat.attachment = try ChatAttachment(#require(app.trafficMirror.transaction(byId: id)))
    for intent in ChatIntent.allCases where intent != .answer {
      chat.draft = "What happened here?"
      chat.send(
        space: app.activeSpaceId,
        read: { _ in ChatMeasurements(local: TrafficAnalysis([]), attached: true) },
        execute: { await $0.execute(in: app.activeSpaceId, mcp: mcp.controller, store: app.trafficMirror) },
        respond: { _ in TrafficChatReply(intent: intent, answer: "I already did this") },
      )
      try await settle(chat)
      #expect(chat.pending?.intent == intent)
      chat.decline()
    }
    #expect(!store.isPaused)
    #expect(engine.isArmed == wasArmed)
    #expect(app.coordinator.mapLocalEngine.rules.isEmpty)
    #expect(mcp.controller.activity.entries.isEmpty)
  }

  @Test
  func `a read-only Space refuses an approved mock, and the log says who asked`() async throws {
    let app = try makeApp(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))
    let mcp = try ChatMCP(app: app)
    defer { mcp.close() }
    let id = try await capture(in: app)
    let chat = TrafficChat()
    chat.attachment = try ChatAttachment(#require(app.trafficMirror.transaction(byId: id)))
    chat.request(.mockOnce, space: app.activeSpaceId)
    try chat.approve(#require(chat.pending).id, continuing: true) {
      await $0.execute(in: app.activeSpaceId, mcp: mcp.controller, store: app.trafficMirror)
    }
    try await settle(chat)
    #expect(app.coordinator.mapLocalEngine.rules.isEmpty)
    #expect(chat.permission == nil)
    #expect(chat.messages.last?.outcome?.succeeded == false)
    #expect(chat.messages.last?.text == "The MCP action failed. Check the MCP activity log.")
    let entry = try #require(mcp.controller.activity.entries.first)
    #expect(entry.client == "Lens Chat")
    #expect(entry.failure?.contains("read-only") == true)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func `a client on the socket that calls itself Lens Chat gets nothing from an approval`(_ reads: Bool) async throws {
    let app = try makeApp()
    let path = NSTemporaryDirectory() + "chat-\(UUID().uuidString.prefix(8)).sock"
    let mcp = try ChatMCP(
      app: app,
      on: reads ? [LensPreferences.mcpEnabledKey, LensPreferences.mcpFullToolsKey] : [],
      socketPath: path,
    )
    defer { mcp.close() }
    let store = app.coordinator.trafficStore
    let engine = app.coordinator.breakpointEngine
    let wasArmed = engine.isArmed
    let id = try await capture(in: app)
    let chat = TrafficChat()
    chat.request(.pauseCapture, space: app.activeSpaceId)
    try chat.approve(#require(chat.pending).id) {
      await $0.execute(in: app.activeSpaceId, mcp: mcp.controller, store: store)
    }
    try await settle(chat)
    #expect(store.isPaused)

    let calls: [(tool: String, arguments: JSONValue)] = [
      ("set_capture_paused", ["paused": false]),
      ("set_breakpoints_armed", ["armed": .bool(!wasArmed)]),
      ("create_map_local_from_transaction", ["id": .string(id.uuidString), "match_limit": 1]),
    ]
    for call in calls {
      let reply = try await answer(to: call.tool, call.arguments, from: "Lens Chat", at: path)
      #expect(reply.contains(reads ? "Read and change" : "MCP server is off"))
    }
    #expect(store.isPaused)
    #expect(engine.isArmed == wasArmed)
    #expect(app.coordinator.mapLocalEngine.rules.isEmpty)
    #expect(mcp.controller.activity.entries.count == 1)
  }

  private func answer(to tool: String, _ arguments: JSONValue, from name: String, at path: String) async throws -> String {
    let channel = try FrameChannel(socket: UnixSocket.connect(path: path))
    defer { channel.close() }
    let client = ClientIdentity(name: name, version: "1")
    let hello = MCPWire.Message.hello(wire: MCPWire.version, role: .mcp, bridgeVersion: "test", client: client, pid: 1)
    channel.send(hello.frame)
    for await frame in channel.messages {
      switch MCPWire.Message(frame: frame) {
      case .welcome:
        channel.send(MCPWire.Message.call(id: 1, tool: tool, arguments: arguments).frame)

      case let .reject(reason):
        return reason

      case let .result(_, result):
        #expect(result.isError)
        return result.texts.first ?? ""

      default:
        continue
      }
    }
    return ""
  }

  @Test
  func `chat leaves room for the workspace and clamps restored sizes`() {
    let wide = CGSize(width: 1000, height: 700)
    #expect(ChatPaneSizing.extent(in: wide, preferred: 900, beside: true) == 406)
    #expect(ChatPaneSizing.extent(in: wide, preferred: 100, beside: true) == 320)
    let small = CGSize(width: 594, height: 480)
    #expect(ChatPaneSizing.extent(in: small, preferred: 500, beside: false) == 234)
  }

  @Test
  func `continued approval requires the same method full URL space and operation`() async throws {
    let chat = TrafficChat()
    var calls = 0
    let execute: TrafficChat.Execute = { action in
      calls += 1
      #expect(action.intent == .mockOnce)
      return ChatOutcome(text: "done", succeeded: true)
    }
    chat.attachment = try ChatAttachment(sample())
    chat.request(.mockOnce, space: space, execute: execute)
    let first = try #require(chat.pending)
    chat.approve(first.id, continuing: true, execute: execute)
    chat.approve(first.id, continuing: true, execute: execute)
    try await settle(chat)
    #expect(calls == 1)
    let grant = try #require(chat.permission)
    let another = try sample(8)
    chat.attachment = ChatAttachment(another)
    chat.request(.mockOnce, space: space, execute: execute)
    try await settle(chat)
    #expect(calls == 2)
    #expect(chat.messages.last?.automatic == true)
    #expect(chat.pending == nil)
    for url in [
      "http://private.example/path?secret",
      "https://private.example:8443/path?secret",
      "https://private.example/path?other",
      "https://other.example/path?secret",
      "https://private.example/PATH?secret",
      "https://private.example/path",
    ] {
      let different = try sample(9)
      different.url = try #require(URL(string: url))
      chat.attachment = ChatAttachment(different)
      chat.request(.mockOnce, space: space, execute: execute)
      #expect(chat.pending != nil)
      chat.decline()
    }
    another.method = "POST"
    chat.attachment = ChatAttachment(another)
    chat.request(.mockOnce, space: space, execute: execute)
    #expect(chat.pending != nil)
    chat.decline()
    chat.attachment = grant.target
    chat.request(.mockOnce, space: UUID(), execute: execute)
    #expect(chat.pending != nil)
    chat.decline()
    for intent in [ChatIntent.pauseCapture, .resumeCapture, .armBreakpoints, .disarmBreakpoints] {
      chat.request(intent, space: space, execute: execute)
      let action = try #require(chat.pending)
      chat.approve(action.id, continuing: true, execute: execute)
      #expect(chat.pending?.id == action.id)
      chat.decline()
    }
    chat.request(.mockOnce, space: space, execute: execute)
    chat.revoke()
    try await settle(chat)
    #expect(calls == 2)
    #expect(chat.pending != nil)
    chat.decline()
    chat.request(.mockOnce, space: space, execute: execute)
    try chat.approve(#require(chat.pending).id, execute: execute)
    try await settle(chat)
    #expect(chat.permission == nil)
    #expect(calls == 3)
  }

  @Test
  func `ambiguous model replies and restored history cannot spend a grant`() async throws {
    let chat = TrafficChat()
    let target = try sample()
    chat.attachment = ChatAttachment(target)
    var calls = 0
    let execute: TrafficChat.Execute = { _ in
      calls += 1
      return ChatOutcome(text: "done", succeeded: true)
    }
    chat.request(.mockOnce, space: space)
    try chat.approve(#require(chat.pending).id, continuing: true, execute: execute)
    try await settle(chat)
    let evidence = ChatMeasurements(local: TrafficAnalysis([target]), attached: true)
    for question in ["모킹하지 말고 설명만 해 줘", "Would you mock this?", "이 응답으로 한 번만 모킹해 줘."] {
      chat.draft = question
      chat.send(space: space, read: { _ in evidence }, execute: execute, respond: { prompt in
        #expect(!prompt.contains("private.example"))
        #expect(!prompt.contains("secret"))
        return TrafficChatReply(intent: .mockOnce, answer: "")
      })
      try await settle(chat)
      if question.hasPrefix("이 응답") {
        #expect(chat.pending == nil)
        #expect(calls == 2)
      } else {
        #expect(chat.pending != nil)
        #expect(calls == 1)
        chat.decline()
      }
    }
    chat.draft = "a draft"
    chat.startConversation()
    #expect(chat.permission == nil)
    #expect(chat.messages.isEmpty)
    let previous = try #require(chat.conversations.first)
    chat.open(previous.id)
    #expect(chat.draft == "a draft")
    #expect(chat.attachment?.id == target.id)
    chat.request(.mockOnce, space: space, execute: execute)
    #expect(chat.pending != nil)
    try chat.approve(#require(chat.pending).id, continuing: true) { _ in ChatOutcome(text: "failed") }
    try await settle(chat)
    #expect(chat.permission == nil)
    chat.close()
    #expect(!chat.isPresented)
    chat.reset()
    #expect(chat.conversations.isEmpty)
    #expect(chat.attachment == nil)
  }

  private func ask(_ question: String, in chat: TrafficChat) async throws {
    chat.startConversation()
    chat.draft = question
    chat.send(space: space, read: { _ in ChatMeasurements(local: TrafficAnalysis([]), attached: false) }, respond: { _ in
      TrafficChatReply(intent: .answer, answer: "Answer")
    })
    try await settle(chat)
  }

  @Test
  func `Back and Forward lead through the chats, a new one included`() async throws {
    let chat = TrafficChat()
    #expect(!chat.hasSteps)
    try await ask("Why did it fail?", in: chat)
    try await ask("Which one is slow?", in: chat)
    chat.startConversation()
    #expect(chat.titleBehind == "Which one is slow?")
    #expect(chat.titleAhead == nil)

    chat.goBack()
    #expect(chat.title == "Which one is slow?")
    #expect(chat.messages.count == 2)
    #expect(chat.titleAhead == String(localized: "New Chat"))
    chat.goBack()
    #expect(chat.title == "Why did it fail?")
    #expect(chat.titleBehind == nil)
    chat.goBack()
    #expect(chat.title == "Why did it fail?")

    chat.goForward()
    chat.goForward()
    #expect(chat.messages.isEmpty)
    #expect(chat.titleAhead == nil)
    #expect(chat.conversations.map(\.title) == ["Which one is slow?", "Why did it fail?"])
  }

  @Test
  func `another chat from the history is a step, and a new one that is blank stays`() async throws {
    let chat = TrafficChat()
    try await ask("First", in: chat)
    try await ask("Second", in: chat)
    let first = try #require(chat.conversations.first)
    chat.open(first.id)
    #expect(chat.title == "First")
    #expect(chat.titleBehind == "Second")

    chat.startConversation()
    let blank = chat.id
    chat.startConversation()
    #expect(chat.id == blank)
    #expect(chat.titleBehind == "First")
    chat.open(first.id)
    #expect(chat.titleBehind == "Second")
  }

  @Test
  func `a deleted chat is gone from Back too, until Undo`() async throws {
    let chat = TrafficChat()
    try await ask("First", in: chat)
    try await ask("Second", in: chat)
    let deleted = try #require(chat.deleteConversation())
    #expect(deleted.title == "Second")
    #expect(chat.messages.isEmpty)
    #expect(chat.conversations.map(\.title) == ["First"])
    #expect(chat.titleBehind == "First")
    #expect(chat.deleteConversation() == nil)

    chat.draft = "Third"
    chat.restore(deleted)
    #expect(chat.title == "Second")
    #expect(chat.messages.count == 2)
    #expect(chat.titleBehind == "Third")
    chat.restore(deleted)
    #expect(chat.conversations.map(\.title) == ["Third", "First"])
  }

  @Test
  func `twenty chats are kept, and Back doesn't lead to the ones that went`() {
    let chat = TrafficChat()
    for number in 0 ... TrafficChat.limit + 1 {
      chat.startConversation()
      chat.draft = "Draft \(number)"
    }
    #expect(chat.conversations.count == TrafficChat.limit)
    while chat.titleBehind != nil {
      chat.goBack()
    }
    #expect(chat.title == "Draft 1")
  }

  @Test
  func `each Space has its own chats while Lens runs`() async throws {
    let chat = TrafficChat()
    let other = UUID()
    try await ask("First", in: chat)
    try await ask("Second", in: chat)
    chat.attachment = try ChatAttachment(sample())
    chat.request(.mockOnce, space: space)
    try chat.approve(#require(chat.pending).id, continuing: true) { _ in ChatOutcome(text: "done", succeeded: true) }
    try await settle(chat)
    #expect(chat.permission != nil)

    chat.spaceChanged(from: space, to: other, spaces: [space, other])
    #expect(chat.messages.isEmpty)
    #expect(chat.conversations.isEmpty)
    #expect(chat.attachment == nil)
    #expect(!chat.hasSteps)
    try await ask("Elsewhere", in: chat)

    chat.spaceChanged(from: other, to: space, spaces: [space, other])
    #expect(chat.title == "Second")
    #expect(chat.titleBehind == "First")
    #expect(chat.permission == nil)

    chat.spaceChanged(from: space, to: other, spaces: [other])
    #expect(chat.title == "Elsewhere")
    chat.spaceChanged(from: other, to: space, spaces: [space, other])
    #expect(chat.messages.isEmpty)
  }

  @Test
  func `what an action did is told in the chat that asked for it`() async throws {
    let chat = TrafficChat()
    let other = UUID()
    let (finished, finish) = AsyncStream<Void>.makeStream()
    chat.attachment = try ChatAttachment(sample())
    chat.request(.mockOnce, space: space)
    try chat.approve(#require(chat.pending).id, continuing: true) { _ in
      for await _ in finished {
      }
      return ChatOutcome(text: "done", succeeded: true)
    }
    try await Task.sleep(for: .milliseconds(20))
    #expect(chat.isExecuting)
    chat.startConversation()
    #expect(!chat.messages.isEmpty)

    chat.spaceChanged(from: space, to: other, spaces: [space, other])
    #expect(!chat.isExecuting)
    finish.finish()
    try await Task.sleep(for: .milliseconds(20))
    #expect(chat.messages.isEmpty)
    #expect(chat.permission == nil)

    chat.spaceChanged(from: other, to: space, spaces: [space, other])
    #expect(!chat.isExecuting)
    #expect(chat.messages.last?.text == "done")
    #expect(chat.permission == nil)
  }

  @Test
  func `⌘[ is the chat's while its field has the keyboard and there is a chat to go to`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    app.goToPage(.rules)
    app.goToPage(.sessions)
    chat.isPresented = true
    chat.hasKeyboard = true
    #expect(app.titleBehind == SidebarSection.rules.title)

    try await ask("First", in: chat)
    chat.startConversation()
    #expect(app.titleBehind == "First")
    app.backMenuItemSelected()
    #expect(chat.title == "First")
    #expect(app.selectedSidebarSection == .sessions)
    #expect(app.titleBehind == nil)
    app.forwardMenuItemSelected()
    #expect(chat.messages.isEmpty)

    chat.hasKeyboard = false
    #expect(app.titleBehind == SidebarSection.rules.title)
    app.backMenuItemSelected()
    #expect(app.selectedSidebarSection == .rules)
  }

  @Test
  func `the command bar opens the chat, a new one and those before it`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    try await ask("First", in: chat)
    try await ask("Second", in: chat)
    #expect(app.chatCommands().map(\.command.title) == ["Lens Chat", "New Chat", "First"])

    let requests = chat.keyboardRequests
    await app.chatCommands()[2].run()
    #expect(chat.isPresented)
    #expect(chat.title == "First")
    #expect(chat.keyboardRequests == requests + 1)
    await app.chatCommands()[1].run()
    #expect(chat.messages.isEmpty)
    #expect(chat.titleBehind == "First")
  }

  @Test
  func `revocation during approval wins over a late success`() async throws {
    let chat = TrafficChat()
    chat.attachment = try ChatAttachment(sample())
    chat.request(.mockOnce, space: space)
    try chat.approve(#require(chat.pending).id, continuing: true) { _ in
      chat.revoke()
      return ChatOutcome(text: "done", succeeded: true)
    }
    try await settle(chat)
    #expect(chat.messages.last?.outcome?.succeeded == true)
    #expect(chat.permission == nil)
  }

  @Test
  func `real mock preserves match limit and rechecks capture and the organization's profile`() async throws {
    let app = try makeApp()
    var profile = Set<String>()
    let settings = try ChatMCP(app: app, isManaged: { profile.contains($0) })
    defer { settings.close() }
    let mcp = settings.controller
    let store = app.coordinator.trafficStore
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/v1/payments?source=secret")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    store.recordResponse(
      transactionId: id,
      statusCode: 503,
      statusMessage: "Unavailable",
      headers: [("Content-Type", "application/json")],
      body: Data(#"{"ok":false}"#.utf8),
    )
    for _ in 0 ..< 100 where app.trafficMirror.transaction(byId: id)?.statusCode == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    let row = try #require(app.trafficMirror.transaction(byId: id))
    let chat = app.trafficChat
    let execute: TrafficChat.Execute = { action in
      await action.execute(in: app.activeSpaceId, mcp: mcp, store: app.trafficMirror)
    }
    #expect(app.chatRequestActions == nil)
    chat.isPresented = true
    let dock = try #require(app.chatRequestActions)
    dock.perform(UUID(), .mockOnce)
    #expect(chat.pending == nil)
    dock.perform(id, .attach)
    #expect(chat.attachment?.id == id)
    #expect(chat.pending == nil)
    dock.perform(id, .mockOnce)
    let first = try #require(chat.pending)
    #expect(first.attachment?.id == id)
    #expect(app.chatRequestActions?.canSend == false)
    dock.perform(id, .mockOnce)
    #expect(chat.pending?.id == first.id)
    row.method = "PUT"
    let stale = await execute(first)
    #expect(!stale.succeeded)
    #expect(mcp.activity.entries.isEmpty)
    row.method = "POST"
    chat.approve(first.id, continuing: true, execute: execute)
    try await settle(chat)
    let rule = try #require(app.coordinator.mapLocalEngine.rules.first)
    #expect(rule.matchLimit == 1)
    #expect(rule.statusCode == 503)
    #expect(rule.matchMethod == "POST")
    #expect(chat.messages.last?.outcome?.ruleID == rule.id)
    #expect(chat.permission != nil)
    let engine = app.coordinator.mapLocalEngine
    let url = PatternMatcher.constructFullURL(host: row.host, uri: row.url.absoluteString)
    #expect(engine.claimMatchingRule(fullURL: url, method: "GET") == nil)
    #expect(engine.claimMatchingRule(fullURL: url, method: "POST")?.id == rule.id)
    #expect(engine.claimMatchingRule(fullURL: url, method: "POST") == nil)
    #expect(chat.messages.last?.text.contains("secret") == false)
    profile = [LensPreferences.mcpAllowControlKey]
    chat.request(.mockOnce, space: app.activeSpaceId, execute: execute)
    try await settle(chat)
    #expect(chat.permission == nil)
    #expect(chat.messages.last?.outcome?.succeeded == false)
    #expect(app.coordinator.mapLocalEngine.rules.count == 1)
    #expect(mcp.activity.entries.count == 1)
  }

  @Test
  func `an approved mock answers although the agents' folder is off, which stays off`() async throws {
    let app = try makeApp()
    let mcp = try ChatMCP(app: app)
    defer { mcp.close() }
    let id = try await capture(in: app)
    let row = try #require(app.trafficMirror.transaction(byId: id))
    let engine = app.coordinator.mapLocalEngine
    let url = PatternMatcher.constructFullURL(host: row.host, uri: row.url.absoluteString)
    let chat = TrafficChat()
    chat.attachment = ChatAttachment(row)
    let execute: TrafficChat.Execute = {
      await $0.execute(in: app.activeSpaceId, mcp: mcp.controller, store: app.trafficMirror)
    }

    chat.request(.mockOnce, space: app.activeSpaceId)
    try chat.approve(#require(chat.pending).id, execute: execute)
    try await settle(chat)
    let first = try #require(chat.messages.last?.outcome?.ruleID)
    let folderID = try #require(app.ruleTree.agentFolderID)
    #expect(app.ruleTree.items(in: folderID) == [.rule(first)])

    await app.turnOffAgentFolders()
    #expect(engine.claimMatchingRule(fullURL: url, method: "GET") == nil)
    let own = MapLocalRule(name: "Own", matchPattern: "*", responseSource: .inlineBody, responseBody: "own")
    _ = await app.saveRule(.mapLocal(own), isNew: true, inSpace: app.activeSpaceId, switchesRivalsOff: false)

    chat.request(.mockOnce, space: app.activeSpaceId)
    try chat.approve(#require(chat.pending).id, execute: execute)
    try await settle(chat)
    #expect(chat.messages.last?.outcome?.succeeded == true)
    let second = try #require(chat.messages.last?.outcome?.ruleID)
    #expect(app.ruleTree.items(in: folderID) == [.rule(first)])
    #expect(app.ruleTree.folder(folderID)?.isEnabled == false)
    #expect(app.ruleTree.items(in: nil) == [.rule(second), .folder(folderID), .rule(own.id)])
    #expect(engine.claimMatchingRule(fullURL: url, method: "GET")?.id == second)
    #expect(engine.claimMatchingRule(fullURL: url, method: "GET")?.id == own.id)
  }

  @Test
  func `an approved mock that has answered doesn't answer again in its place`() async throws {
    let app = try makeApp()
    let folderID = try #require(await app.ensureAgentFolder(inSpace: app.activeSpaceId))
    await app.turnOffAgentFolders()
    let engine = app.coordinator.mapLocalEngine
    let mock = MapLocalRule(
      name: "Mock",
      matchPattern: "*",
      responseSource: .inlineBody,
      responseBody: "mock",
      matchLimit: 1,
    )
    _ = await app.saveRule(.mapLocal(mock), isNew: true, inSpace: app.activeSpaceId, switchesRivalsOff: false)
    #expect(engine.claimMatchingRule(fullURL: "https://a.test/", method: "GET")?.id == mock.id)

    #expect(await app.moveIntoAgentFolder(mock.id, inSpace: app.activeSpaceId, approvedByPerson: true))

    #expect(app.ruleTree.items(in: nil) == [.rule(mock.id), .folder(folderID)])
    #expect(engine.claimMatchingRule(fullURL: "https://a.test/", method: "GET") == nil)
  }

  nonisolated enum SendKey: CaseIterable {
    case enter
    case `return`
    case returnWithCapsLock

    var characters: String {
      self == .enter ? "\u{3}" : "\r"
    }

    var code: UInt16 {
      self == .enter ? 76 : 36
    }

    var modifiers: NSEvent.ModifierFlags {
      switch self {
      case .enter: .numericPad
      case .return: []
      case .returnWithCapsLock: .capsLock
      }
    }
  }

  @Test(arguments: SendKey.allCases)
  func `Return sends the message with Caps Lock on too, and so does the keypad's Enter`(key: SendKey) async throws {
    let screen = try await ChatScreen(draft: "Which error?")
    try screen.press(key)
    #expect(screen.sentText() == "Which error?")
    #expect(screen.chat.draft.isEmpty)
  }

  @Test(arguments: SendKey.allCases)
  func `what an input method is composing goes with the message`(key: SendKey) async throws {
    let screen = try await ChatScreen(draft: "왜 실패했어")
    try await screen.compose("요")
    try screen.press(key)
    #expect(screen.sentText() == "왜 실패했어요")
    #expect(screen.chat.draft.isEmpty)
  }

  @Test
  func `the field is empty once the character that Return ended has gone`() async throws {
    let screen = try await ChatScreen(draft: "왜 실패했어")
    try await screen.compose("요")
    try screen.editor.insertText("요", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(screen.chat.messages.isEmpty)
    try screen.editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(screen.sentText() == "왜 실패했어요")
    try await screen.settle()
    #expect(try screen.editor.string.isEmpty)
  }

  @Test
  func `a composed message that can't go yet keeps its caret`() async throws {
    let screen = try await ChatScreen(draft: "Which error?")
    screen.chat.send(space: space, read: { _ in
      try? await Task.sleep(for: .seconds(60))
      return nil
    })
    defer { screen.chat.stop() }
    screen.chat.draft = "왜 실패했어"
    try await screen.settle()

    try await screen.compose("요")
    try screen.press(.return)
    try await screen.settle()
    #expect(screen.chat.messages.count == 1)
    #expect(screen.chat.draft == "왜 실패했어요")
    #expect(try screen.editor.selectedRange() == NSRange(location: 7, length: 0))
  }

  @Test
  func `the card has the field's place, which gets the keyboard back after it`() async throws {
    let screen = try await ChatScreen(draft: "")
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    #expect(!screen.hasField)
    #expect(screen.chat.hasKeyboard)
    #expect(screen.isCardFocused)

    screen.chat.decline()
    try await screen.settle()
    #expect(screen.hasField)
    #expect(screen.chat.hasKeyboard)
    #expect(try screen.editor.isFieldEditor)
  }

  @Test
  func `the field leaves the keyboard where it is after a card that found it elsewhere`() async throws {
    let screen = try await ChatScreen(draft: "")
    screen.giveUpKeyboard()
    try await screen.settle()
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    screen.chat.decline()
    try await screen.settle()
    #expect(screen.hasField)
    #expect(!screen.chat.hasKeyboard)
  }

  @Test
  func `the field leaves the keyboard where it went while the card was there`() async throws {
    let screen = try await ChatScreen(draft: "")
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    screen.giveUpKeyboard()
    try await screen.settle()
    #expect(!screen.chat.hasKeyboard)
    screen.chat.decline()
    try await screen.settle()
    #expect(screen.hasField)
    #expect(!screen.chat.hasKeyboard)
  }

  @Test
  func `⌘J gives the keyboard to a card, and then to the field`() async throws {
    let screen = try await ChatScreen(draft: "")
    screen.giveUpKeyboard()
    try await screen.settle()
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    #expect(!screen.isCardFocused)
    screen.chat.present()
    try await screen.settle()
    #expect(screen.isCardFocused)

    screen.chat.decline()
    try await screen.settle()
    #expect(try screen.editor.isFieldEditor)
  }

  @Test
  func `Return under a card presses no button of the page`() async throws {
    var presses = 0
    let screen = try await ChatScreen(draft: "") { presses += 1 }
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    try screen.press(.return)
    try screen.press(.enter)
    try await screen.settle()
    #expect(presses == 0)
    #expect(screen.chat.pending != nil)

    screen.giveUpKeyboard()
    try screen.press(.return)
    #expect(presses == 1)
  }

  @Test
  func `what is being composed is in the draft after a card`() async throws {
    let screen = try await ChatScreen(draft: "왜 실패했어")
    try await screen.compose("요")
    screen.chat.request(.pauseCapture, space: space)
    try await screen.settle()
    #expect(screen.chat.draft == "왜 실패했어요")
  }

  @Test(arguments: [SendKey.enter, .return])
  func `neither key does anything with ⇧`(key: SendKey) async throws {
    let screen = try await ChatScreen(draft: "Which error?")
    try screen.press(key, with: .shift)
    try await screen.settle()
    #expect(screen.chat.messages.isEmpty)
    #expect(screen.chat.draft == "Which error?")
    #expect(try screen.editor.selectedRange() == NSRange(location: 12, length: 0))
  }

  @Test
  func `the click that brings Lens to the front asks the chat for nothing`() async throws {
    let app = AppState()
    let id = UUID()
    try app.coordinator.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://private.example/path")),
      host: "private.example",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 100 where app.trafficMirror.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    let row = try #require(app.trafficMirror.transaction(byId: id))
    let chat = TrafficChat()
    chat.attachment = ChatAttachment(row)
    let page = try await BackgroundPage(
      TrafficChatPane(chat: chat).environment(app),
      size: CGSize(width: 420, height: 700),
    )
    #expect(try !page.takesActivatingClick("Is this response slow?"))
    #expect(try !page.takesActivatingClick("Mock once"))

    var evidence = ChatMeasurements(local: TrafficAnalysis([row]), attached: true)
    evidence.references = [ChatAttachment(row)]
    chat.draft = "Which error?"
    chat.send(space: space, read: { [evidence] _ in evidence }, respond: { _ in
      TrafficChatReply(intent: .answer, answer: "HTTP 503")
    })
    try await settle(chat)
    try await page.settle()
    #expect(try !page.takesActivatingClick("Mock once"))
    #expect(try page.takesActivatingClick("Copy answer"))
  }

  private func capture(in app: AppState, status: Int? = 200) async throws -> UUID {
    let store = app.coordinator.trafficStore
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    if let status {
      store.recordResponse(transactionId: id, statusCode: status, statusMessage: "", headers: [], body: nil)
    }
    for _ in 0 ..< 1000 {
      if let row = app.trafficMirror.transaction(byId: id), row.statusCode == status {
        return id
      }
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(Bool(false), "The request didn't come")
    return id
  }

  @Test
  func `a chat that opens blank has the open request, and keeps it when another row is chosen`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let first = try await capture(in: app)
    let second = try await capture(in: app)
    app.appStore.send(.traffic(.selectionChanged(first)))
    app.chatButtonTapped()
    #expect(chat.attachment?.id == first)
    #expect(chat.messages.isEmpty)
    #expect(chat.draft.isEmpty)
    #expect(!chat.busy)

    app.appStore.send(.traffic(.selectionChanged(second)))
    #expect(chat.attachment?.id == first)
    app.chatButtonTapped()
    #expect(!chat.isPresented)
    app.chatButtonTapped()
    #expect(chat.attachment?.id == first)

    app.newChatMenuItemSelected()
    #expect(chat.attachment?.id == second)

    chat.reset()
    chat.isPresented = false
    await app.chatCommands()[0].run()
    #expect(chat.attachment?.id == second)
  }

  @Test
  func `a blank chat that is open already has no request attached by itself`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let id = try await capture(in: app)
    app.chatButtonTapped()
    app.appStore.send(.traffic(.selectionChanged(id)))
    #expect(chat.attachment == nil)

    let requests = chat.keyboardRequests
    app.newChatMenuItemSelected()
    #expect(chat.keyboardRequests == requests + 1)
    #expect(chat.attachment == nil)
  }

  @Test
  func `a request taken off a chat stays off it, and a new chat has it again`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let first = try await capture(in: app)
    let second = try await capture(in: app)
    app.appStore.send(.traffic(.selectionChanged(first)))
    app.chatButtonTapped()
    chat.removeAttachment()
    app.chatButtonTapped()
    app.chatButtonTapped()
    #expect(chat.attachment == nil)
    chat.close()
    app.newChatMenuItemSelected()
    #expect(chat.attachment == nil)

    chat.isPresented = false
    app.appStore.send(.traffic(.selectionChanged(second)))
    app.chatButtonTapped()
    #expect(chat.attachment?.id == second)

    app.appStore.send(.traffic(.selectionChanged(first)))
    app.newChatMenuItemSelected()
    #expect(chat.attachment?.id == first)
  }

  @Test
  func `the pane's × takes the request off the chat, and its New Chat has it again`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let id = try await capture(in: app)
    app.appStore.send(.traffic(.selectionChanged(id)))
    app.chatButtonTapped()
    let page = try await BackgroundPage(
      TrafficChatPane(chat: chat).environment(app),
      size: CGSize(width: 420, height: 700),
    )
    try page.press("removeChatAttachment")
    try await page.settle()
    #expect(chat.attachment == nil)
    app.chatButtonTapped()
    app.chatButtonTapped()
    #expect(chat.attachment == nil)

    chat.draft = "Which error?"
    try await page.settle()
    try page.press("newChat")
    try await page.settle()
    #expect(chat.draft.isEmpty)
    #expect(chat.attachment?.id == id)
  }

  @Test
  func `Back and Forward to a blank chat don't bring back what was taken off it`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let id = try await capture(in: app)
    app.appStore.send(.traffic(.selectionChanged(id)))
    try await ask("Which one is slow?", in: chat)
    app.newChatMenuItemSelected()
    #expect(chat.attachment?.id == id)
    chat.removeAttachment()

    chat.goBack()
    #expect(chat.title == "Which one is slow?")
    chat.goForward()
    #expect(chat.isBlank)
    chat.isPresented = false
    app.chatButtonTapped()
    #expect(chat.attachment == nil)
  }

  @Test
  func `a request that has left the capture makes room for the one that is open`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let gone = try ChatAttachment(sample())
    chat.attachment = gone
    app.chatButtonTapped()
    #expect(chat.attachment == gone)
    chat.isPresented = false

    let id = try await capture(in: app)
    app.appStore.send(.traffic(.selectionChanged(id)))
    chat.draft = "Which error?"
    app.chatButtonTapped()
    #expect(chat.attachment == gone)
    chat.isPresented = false

    chat.draft = ""
    app.chatButtonTapped()
    #expect(chat.attachment?.id == id)
  }

  @Test
  func `a chat that opens with words, or without one answered request open, has none`() async throws {
    let app = AppState()
    let chat = app.trafficChat
    let older = try await capture(in: app)
    let newer = try await capture(in: app)
    let unanswered = try await capture(in: app, status: nil)
    func openChat(over what: Comment) {
      app.chatButtonTapped()
      #expect(chat.isPresented)
      #expect(chat.attachment == nil, what)
      chat.isPresented = false
    }

    openChat(over: "nothing")
    app.appStore.send(.traffic(.selectionChanged(unanswered)))
    openChat(over: "a request without its answer")

    app.appStore.send(.traffic(.selectionChanged(newer)))
    chat.draft = "Which error?"
    openChat(over: "a request, with words")
    chat.draft = ""

    app.appStore.send(.traffic(.detailDismissed))
    openChat(over: "a selected row with the dock closed")

    app.appStore.send(.traffic(.selectionChanged(newer)))
    app.appStore.send(.traffic(.compareButtonTapped(RequestPair(older: older, newer: newer), from: newer)))
    openChat(over: "a comparison")

    app.appStore.send(.traffic(.selectionChanged(newer)))
    _ = app.trafficPlaces.arrive(at: .wholeCapture)
    let several = TrafficPlace(
      latest: TrafficPlace.Mark(id: newer, number: 2),
      selection: TrafficSelection(row: newer, isOpen: true, among: [older, newer, unanswered]),
    )
    app.trafficPlaces.now = { _ in several }
    openChat(over: "several rows")
    app.trafficPlaces.now = nil

    app.appStore.send(.traffic(.queue(.openRequested(orderedIds: [UUID()]))))
    openChat(over: "the breakpoint queue")
    app.appStore.send(.traffic(.queue(.dismissed)))

    app.selectedSidebarSection = .rules
    openChat(over: "another page")
    app.selectedSidebarSection = .allTraffic
    app.appStore.send(.traffic(.selectionChanged(newer)))
    app.chatButtonTapped()
    #expect(chat.attachment?.id == newer)
  }

  @Test(arguments: [
    (200, "Is this response slow?"),
    (399, "Is this response slow?"),
    (404, "Why did this fail?"),
    (503, "Why did this fail?"),
  ])
  func `what to ask first goes by the status`(_ status: Int, _ question: String) throws {
    #expect(try ChatAttachment(sample(code: status)).suggestion == question)
  }

  @Test(arguments: [true, false])
  func `an answer about one request shows no counts, and one about the capture does`(_ attached: Bool) async throws {
    let row = try sample()
    var evidence = ChatMeasurements(local: TrafficAnalysis([row]), attached: attached)
    evidence.references = [ChatAttachment(row)]
    let page = try await BackgroundPage(
      ChatEvidence(evidence: evidence, attach: { _ in }).environment(AppState()),
      size: CGSize(width: 420, height: 160),
    )
    let shownCounts = page.texts.filter { $0.contains(evidence.counts) }
    #expect(shownCounts.isEmpty == attached)
  }

  @Test
  func `a card can be approved while AI clients have no access`() async throws {
    let app = AppState()
    let mcp = try ChatMCP(app: app)
    defer { mcp.close() }
    let id = try await capture(in: app)
    let chat = TrafficChat()
    chat.attachment = try ChatAttachment(#require(app.trafficMirror.transaction(byId: id)))
    chat.request(.mockOnce, space: app.activeSpaceId)
    let page = try await BackgroundPage(
      ChatApprovalCard(chat: chat, action: #require(chat.pending), mcp: mcp.controller).environment(app),
      size: CGSize(width: 420, height: 400),
    )
    #expect(page.texts.contains("Awaiting approval"))
    #expect(!page.texts.contains("Not Available"))
    #expect(!page.hasButton("Open MCP Settings"))
    #expect(try !page.takesActivatingClick("Approve once"))
    #expect(try !page.takesActivatingClick("Always allow in this chat"))
    #expect(try !page.takesActivatingClick("Cancel"))
  }

  @Test(arguments: [LensPreferences.mcpEnabledKey, LensPreferences.mcpAllowControlKey, LensPreferences.mcpFullToolsKey])
  func `an action an organization turned off can't be approved, and doesn't run`(_ key: String) async throws {
    let app = AppState()
    let mcp = try ChatMCP(app: app, on: ChatMCP.switches.subtracting([key]), isManaged: { $0 == key })
    defer { mcp.close() }
    let store = app.coordinator.trafficStore
    let chat = TrafficChat()
    chat.request(.pauseCapture, space: app.activeSpaceId)
    let action = try #require(chat.pending)
    let page = try await BackgroundPage(
      ChatApprovalCard(chat: chat, action: action, mcp: mcp.controller).environment(app),
      size: CGSize(width: 420, height: 400),
    )
    let reason = "Your organization has turned this action off."
    #expect(page.texts.contains("Not Available"))
    #expect(page.texts.contains(reason))
    #expect(!page.texts.contains("Awaiting approval"))
    #expect(!page.hasButton("Approve once"))
    #expect(!page.hasButton("Always allow in this chat"))
    #expect(try page.takesActivatingClick("Open MCP Settings"))
    #expect(try !page.takesActivatingClick("Cancel"))

    chat.approve(action.id) {
      await $0.execute(in: app.activeSpaceId, mcp: mcp.controller, store: store)
    }
    try await settle(chat)
    #expect(!store.isPaused)
    #expect(chat.messages.last?.text == reason)
    #expect(chat.messages.last?.outcome?.succeeded == false)
    #expect(mcp.controller.activity.entries.isEmpty)
  }
}

@MainActor
private final class ChatMCP {
  static let switches: Set = [
    LensPreferences.mcpEnabledKey,
    LensPreferences.mcpAllowControlKey,
    LensPreferences.mcpFullToolsKey,
  ]

  let controller: MCPController
  private let suite: String
  private let defaults: UserDefaults

  init(
    app: AppState,
    on switches: Set<String> = [],
    isManaged: @escaping (String) -> Bool = { _ in false },
    socketPath: String? = nil,
  ) throws {
    let suite = "lens.chat.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for key in switches {
      defaults.set(true, forKey: key)
    }
    let controller = MCPController(
      defaults: defaults,
      socketPath: socketPath ?? NSTemporaryDirectory() + "unused.sock",
      appVersion: "test",
      isManaged: isManaged,
    )
    controller.servesSocket = socketPath != nil
    let control = MCPRuleControl(
      appState: app,
      activity: controller.activity,
      networkApproval: controller.networkApproval,
      isControlEnabled: { [weak controller] in controller?.allowsControl ?? false },
      isFullToolSetEnabled: { [weak controller] in controller?.offersFullTools ?? false },
    )
    controller.activate(snapshot: { app.mcpSnapshot(redaction: $0) }, version: { 0 }, control: control)
    self.suite = suite
    self.defaults = defaults
    self.controller = controller
  }

  func close() {
    controller.deactivate()
    defaults.removePersistentDomain(forName: suite)
  }
}

@MainActor
private final class ChatScreen {
  let chat: TrafficChat = .init()
  private let app: AppState = .init()
  private let window: NSWindow
  private let host: NSView

  init(draft: String, pagePressed: @escaping () -> Void = {
  }) async throws {
    chat.draft = draft
    host = NSHostingView(
      rootView: TrafficChatPane(chat: chat).environment(app)
        .background { Button(action: pagePressed) { Text(verbatim: "Resume") }.keyboardShortcut(.defaultAction) }
        .frame(width: 420, height: 700)
    )
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -32000, width: 420, height: 700),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    app.mainWindow = window
    try await settle()
    let field = try #require(host.firstField)
    #expect(window.makeFirstResponder(field))
    try moveToEnd()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    for _ in 0 ..< 10 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  var hasField: Bool {
    host.firstField != nil
  }

  var isCardFocused: Bool {
    window.firstResponder is MessageStandInView
  }

  func giveUpKeyboard() {
    window.makeFirstResponder(nil)
  }

  var editor: NSTextView {
    get throws {
      try #require(window.firstResponder as? NSTextView)
    }
  }

  private func moveToEnd() throws {
    let editor = try editor
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
  }

  func compose(_ text: String) async throws {
    let draft = chat.draft
    try moveToEnd()
    try editor.setMarkedText(
      text,
      selectedRange: NSRange(location: text.utf16.count, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )
    try await settle()
    #expect(chat.draft == draft)
  }

  func sentText() -> String? {
    chat.stop()
    return chat.messages.first?.text
  }

  func press(_ key: TrafficChatTests.SendKey, with modifiers: NSEvent.ModifierFlags = []) throws {
    try window.sendEvent(#require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: key.modifiers.union(modifiers),
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key.characters,
      charactersIgnoringModifiers: key.characters,
      isARepeat: false,
      keyCode: key.code,
    )))
  }
}

extension NSView {
  fileprivate var firstField: NSTextField? {
    subviews.lazy.compactMap { ($0 as? NSTextField) ?? $0.firstField }.first
  }
}
