import Foundation
import LensMCPProtocol
import ProxyEngine

extension MCPToolbox {
  static let pausedNotice = """
    Each paused request or response holds the app until resolve_breakpoint forwards or drops it. \
    Breakpoints an AI client created are forwarded unchanged when auto_resumes_in_ms runs out.
    """

  func listPaused(_ arguments: ToolArguments) async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let timeout = try arguments.int("timeout_seconds", in: 0 ... 120, default: 0)
    let maxBytes = try arguments.int("max_body_bytes", in: 1 ... 524_288, default: 16384)

    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(timeout))
    var paused = await control.pausedBreakpoints()
    while paused.isEmpty, clock.now < deadline {
      do {
        try await Task.sleep(for: min(pollInterval, deadline - clock.now))
      } catch {
        break
      }
      paused = await control.pausedBreakpoints()
    }

    let inventory = await control.ruleInventory()
    let snapshot = await snapshots.snapshot()
    let redactor = Redactor(policy: snapshot.redaction)
    let now = Date()
    var blocks = [String]()
    let entries: [JSONValue] = paused.map { breakpoint in
      let interception = breakpoint.interception
      let isResponse = interception.phase == .response
      let rendered = BodyRenderer(
        label: isResponse ? "PAUSED RESPONSE" : "PAUSED REQUEST",
        transactionID: interception.transactionId,
        offset: 0,
        maxBytes: maxBytes,
        captureLimit: snapshot.status.captureLimitBytes,
      ).render(interception.body, headers: interception.headers, include: true)
      blocks += rendered.blocks
      var fields: [String: JSONValue] = [
        "id": .string(interception.id.uuidString),
        "transaction_id": .string(interception.transactionId.uuidString),
        "phase": .string(isResponse ? "response" : "request"),
        "waiting_ms": .integer(Self.milliseconds(from: interception.createdAt, to: now)),
        "auto_resumes_in_ms": breakpoint.autoResumeAt.map { .integer(max(Self.milliseconds(from: now, to: $0), 0)) }
          ?? .null,
        "rule": [
          "id": .string(interception.matchedRule.id.uuidString),
          "name": .string(interception.matchedRule.name),
          "via_mcp": .bool(inventory.agentRuleIDs.contains(interception.matchedRule.id)),
        ],
        "method": .string(interception.method),
        "url": .string(URL(string: interception.url).map(redactor.url) ?? interception.url),
        "headers": .array(interception.headers.map { name, value in
          [.string(name), .string(redactor.headerValue(name: name, value: value))]
        }),
        "body": rendered.meta,
      ]
      if isResponse {
        fields["status"] = interception.statusCode.map { .integer(Int($0)) } ?? .null
        fields["status_message"] = interception.statusMessage.map(JSONValue.string) ?? .null
      }
      return .object(fields)
    }

    let output: JSONValue = [
      "notice": .string(Self.untrustedNotice + " " + Self.redactionNote(snapshot.redaction) + " " + Self.pausedNotice),
      "paused": .array(entries),
      "breakpoints_armed": .bool(inventory.breakpointsArmed),
      "timed_out": .bool(timeout > 0 && paused.isEmpty),
    ]
    return ToolResult(texts: [output.encoded()] + blocks)
  }

  func resolveBreakpoint(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a paused breakpoint id from list_paused")
    guard let action = try arguments.string("action"), ["resume", "drop"].contains(action) else {
      throw ToolFailure(message: "`action` must be resume or drop.")
    }
    let edits = try BreakpointEdits(arguments)
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    guard let paused = await control.pausedBreakpoints().first(where: { $0.interception.id == id }) else {
      throw ToolFailure(
        message: "No breakpoint with id \(id.uuidString) is paused anymore: it was resumed, dropped or timed out. "
          + "Call list_paused."
      )
    }

    let decision: BreakpointDecision
    var removedEncoding = false
    if action == "drop" {
      guard edits.isEmpty else {
        throw ToolFailure(message: "Edits only apply with action resume; drop discards the paused traffic.")
      }
      decision = .drop(interceptionID: id)
    } else if edits.isEmpty {
      decision = .resumeOriginal(interceptionID: id)
    } else {
      let edited = try edits.apply(to: paused.interception)
      removedEncoding = edited.removedContentEncoding
      decision = .resume(edited.interception)
    }

    do {
      try await control.resolveBreakpoint(decision, client: client)
    } catch {
      throw ToolFailure(message: error.message)
    }
    let resolved =
      switch decision {
      case .resumeOriginal: "resume_original"
      case .resume: "resume_edited"
      case .drop: "drop"
      }
    return [
      "id": .string(id.uuidString),
      "resolved": .string(resolved),
      "removed_content_encoding": .bool(removedEncoding),
    ]
  }

  private static func milliseconds(from start: Date, to end: Date) -> Int {
    Int((end.timeIntervalSince(start) * 1000).rounded())
  }
}

private struct BreakpointEdits {
  var line: RequestLineEdits
  var message: MessageEdits
  var status: Int?
  var statusMessage: String?

  init(_ arguments: ToolArguments) throws(ToolFailure) {
    line = try RequestLineEdits(arguments)
    message = try MessageEdits(arguments)
    status = try arguments.optionalInt("status", in: 100 ... 599)
    statusMessage = try arguments.string("status_message")
  }

  var isEmpty: Bool {
    line.isEmpty && message.isEmpty && status == nil && statusMessage == nil
  }

  func apply(
    to original: BreakpointInterception
  ) throws(ToolFailure) -> (interception: BreakpointInterception, removedContentEncoding: Bool) {
    var edited = original
    switch original.phase {
    case .request:
      guard status == nil, statusMessage == nil else {
        throw ToolFailure(message: "`status` and `status_message` only apply to paused responses.")
      }
      (edited.method, edited.url) = try line.apply(method: original.method, url: original.url)

    case .response:
      guard line.isEmpty else {
        throw ToolFailure(message: "`method` and `url` only apply to paused requests.")
      }
      if let status {
        edited.statusCode = UInt(status)
      }
      if let statusMessage {
        edited.statusMessage = statusMessage
      }
    }

    let message = message.apply(headers: original.headers, body: original.body)
    edited.headers = message.headers
    edited.body = message.body
    return (edited, message.removedContentEncoding)
  }
}
