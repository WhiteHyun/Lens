import Foundation
import LensCoreKit
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import TrafficFeature

struct ChatAttachment: Equatable {
  let id: UUID
  let number: Int

  let method: String
  let url: URL
  let status: Int?
  let duration: TimeInterval?

  var route: String {
    (url.host() ?? "") + url.path(percentEncoded: true)
  }

  var suggestion: String {
    (status ?? 0) >= 400
      ? String(localized: "Why did this fail?")
      : String(localized: "Is this response slow?")
  }

  func matches(_ row: HttpTransaction) -> Bool {
    row.id == id && row.method == method
      && row.url.absoluteString.utf8.elementsEqual(url.absoluteString.utf8)
      && row.statusCode == status && row.connectionState == .completed && !row.isUninspectedTunnel
  }

  init(_ transaction: HttpTransaction) {
    method = transaction.method
    url = transaction.url
    status = transaction.statusCode
    duration = transaction.duration
    id = transaction.id
    number = transaction.sequenceNumber
  }
}

struct ChatMockPermission {
  let space: UUID
  let target: ChatAttachment

  func allows(_ proposal: ChatProposal) -> Bool {
    guard proposal.space == space, proposal.intent == .mockOnce, let candidate = proposal.attachment else { return false }
    return candidate.method == target.method
      && candidate.url.absoluteString.utf8.elementsEqual(target.url.absoluteString.utf8)
  }
}

struct ChatOutcome {
  let text: String
  var succeeded = false
  var ruleID: UUID?
}

struct ChatMeasurements {
  let counts: String
  let details: String
  let source: String?
  private(set) var showsRecentErrors: Bool
  var references: [ChatAttachment] = []

  mutating func leaveOutRecentErrors() {
    guard showsRecentErrors else { return }
    showsRecentErrors = false
    references = []
  }

  init(local: TrafficAnalysis, attached: Bool) {
    counts = Self.label(local.count, errors: local.errors, p95: local.p95)
    details = local.prompt
    showsRecentErrors = !attached
    source = attached ? nil : String(localized: "Live capture")
  }

  init?(summary: ToolResult) {
    guard
      !summary.isError, let text = summary.texts.first,
      let data = try? JSONValue.decode(text), let totals = data["totals"],
      let count = totals["count"]?.intValue, let errors = totals["errors"]?.intValue
    else { return nil }
    let p95 = totals["p95_ms"]?.intValue
    counts = Self.label(count, errors: errors, p95: p95)
    let codes = (data["groups"]?.arrayValue ?? []).prefix(10).compactMap { row -> String? in
      guard
        let key = row["key"]?.stringValue, let code = Int(key), (100 ... 599).contains(code),
        let value = row["count"]?.intValue
      else { return nil }
      return "\(code) × \(value)"
    }
    details = """
      Requests: \(count) including \(totals["in_flight"]?.intValue ?? 0) in flight. Errors: \(errors). HTTP status counts: \(codes.joined(separator: ", ")).
      Duplicate requests: \(totals["duplicates"]?.intValue ?? 0). N+1 requests: \(totals["n_plus_one"]?.intValue ?? 0).
      Median ms: \(totals["p50_ms"]?.intValue.map(String.init) ?? "unknown"). P95 ms: \(p95.map(String.init) ?? "unknown").
      """
    showsRecentErrors = true
    source = "MCP · summarize_traffic"
  }

  private static func label(_ count: Int, errors: Int, p95: Int?) -> String {
    let time = p95.map { "\($0) ms" } ?? "—"
    return String(localized: "\(count) requests · \(errors) errors · P95 \(time)")
  }
}

struct ChatProposal: Identifiable {
  let id: UUID = .init()
  let intent: ChatIntent
  let space: UUID
  let attachment: ChatAttachment?

  var permission: ChatMockPermission? {
    guard intent == .mockOnce, let attachment else { return nil }
    return ChatMockPermission(space: space, target: attachment)
  }

  var title: String {
    switch intent {
    case .pauseCapture: String(localized: "Pause capture")
    case .resumeCapture: String(localized: "Resume capture")
    case .armBreakpoints: String(localized: "Arm breakpoints")
    case .disarmBreakpoints: String(localized: "Disarm breakpoints")
    case .mockOnce: String(localized: "Mock the attached response once")
    case .answer: ""
    }
  }

  var explanation: String {
    switch intent {
    case .mockOnce:
      String(
        localized: "Save the full URL and response of #\(attachment?.number ?? 0) as an enabled Map Local rule in this Space. It answers the next matching request once."
      )

    case .pauseCapture: String(localized: "Traffic still passes through Lens. New requests won’t appear in the capture.")

    case .resumeCapture: String(localized: "New requests will appear in the live capture again.")

    case .armBreakpoints: String(localized: "Enabled breakpoint rules can pause matching traffic.")

    case .disarmBreakpoints: String(localized: "New requests will bypass breakpoint rules.")

    case .answer: ""
    }
  }

  var change: ChatChange? {
    switch intent {
    case .pauseCapture, .resumeCapture: .setCapturePaused(intent == .pauseCapture)
    case .armBreakpoints, .disarmBreakpoints: .setBreakpointsArmed(intent == .armBreakpoints)
    case .mockOnce: attachment.map { ChatChange.mockOnce(transaction: $0.id) }
    case .answer: nil
    }
  }

  func refusal(by mcp: MCPController) -> String? {
    guard let change, mcp.isTurnedOffByOrganization(change) else { return nil }
    return String(localized: "Your organization has turned this action off.")
  }
}

extension AppState {
  fileprivate static let chatClient: ClientIdentity = .init(name: "Lens Chat", version: "1")

  var chatRequestActions: ChatRequestActions? {
    let chat = trafficChat
    guard chat.isPresented, !isSessionInFront else { return nil }
    return ChatRequestActions(canSend: !chat.busy && chat.pending == nil) { [weak self] id, action in
      guard let self, attachToChat(id), action == .mockOnce else { return }
      trafficChat.request(.mockOnce, space: activeSpaceId, execute: executeChatProposal)
    }
  }

  @discardableResult
  func attachToChat(_ id: UUID) -> Bool {
    guard
      trafficChat.isPresented, !trafficChat.busy, trafficChat.pending == nil, !isSessionInFront,
      let row = trafficMirror.transaction(byId: id), row.connectionState == .completed, !row.isUninspectedTunnel
    else { return false }
    trafficChat.attachment = ChatAttachment(row)
    return true
  }

  func chatMeasurements(attachment: ChatAttachment?) async -> ChatMeasurements? {
    if let attachment {
      guard let row = trafficMirror.transaction(byId: attachment.id), attachment.matches(row) else { return nil }
      var result = ChatMeasurements(local: TrafficAnalysis([row]), attached: true)
      result.references = [attachment]
      return result
    }
    let rows = trafficMirror.transactions
    let recentErrors = rows.reversed().lazy.filter {
      $0.connectionState == .completed && !$0.isUninspectedTunnel && ($0.statusCode ?? 0) >= 400
    }.prefix(2).map(ChatAttachment.init)
    var summary: ChatMeasurements?
    if mcp.isEnabled, let toolbox = mcp.toolbox {
      let result = await toolbox.call("summarize_traffic", arguments: ["group_by": "status"], client: Self.chatClient)
      summary = ChatMeasurements(summary: result)
    }
    var evidence = summary ?? ChatMeasurements(local: TrafficAnalysis(rows), attached: false)
    evidence.references = Array(recentErrors)
    return evidence
  }

  func executeChatProposal(_ proposal: ChatProposal) async -> ChatOutcome {
    await proposal.execute(in: activeSpaceId, mcp: mcp, store: trafficMirror)
  }
}

extension ChatProposal {
  func execute(in activeSpace: UUID, mcp: MCPController, store: TrafficStore) async -> ChatOutcome {
    guard !Task.isCancelled, space == activeSpace, let change, mcp.toolbox != nil else {
      return ChatOutcome(text: String(localized: "The Space changed or Lens isn't ready yet. Nothing was run."))
    }
    if let refusal = refusal(by: mcp) {
      return ChatOutcome(text: refusal)
    }
    if intent == .mockOnce {
      guard let attachment, let row = store.transaction(byId: attachment.id), attachment.matches(row) else {
        return ChatOutcome(text: String(localized: "The attached request is no longer available."))
      }
    }
    do {
      let ruleID = try await mcp.makeApproved(change, as: AppState.chatClient)
      return ChatOutcome(text: String(localized: "Completed · \(title)"), succeeded: true, ruleID: ruleID)
    } catch {
      return ChatOutcome(text: String(localized: "The MCP action failed. Check the MCP activity log."))
    }
  }
}
