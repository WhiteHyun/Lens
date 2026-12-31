import Foundation
import LensMCPProtocol
import ProxyEngine

extension MCPToolbox {
  func replayTransaction(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a transaction id from list_transactions")
    let line = try RequestLineEdits(arguments)
    let message = try MessageEdits(arguments)
    let appliesRules = try arguments.optionalBool("apply_space_rules") ?? true
    let timeout = try arguments.int("timeout_seconds", in: 1 ... 120, default: 30)
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }

    let snapshot = await snapshots.snapshot()
    guard let source = snapshot.transactions.first(where: { $0.id == id }) else {
      throw ToolFailure(message: "No captured transaction with id \(id.uuidString). Call list_transactions.")
    }
    guard !source.isWebSocket else {
      throw ToolFailure(message: "WebSocket connections can't be replayed; replay_transaction sends HTTP requests.")
    }
    let requestLine = try line.apply(method: source.method, url: source.url.absoluteString)
    guard let url = URL(string: requestLine.url) else {
      throw ToolFailure(message: "The captured URL can't be sent again; pass `url`.")
    }
    let edited = message.apply(headers: source.requestHeaders, body: source.requestBody)
    let request = ReplayRequest(
      source: .transaction(id),
      method: requestLine.method,
      url: url,
      headers: edited.headers,
      body: edited.body,
      appliesRules: appliesRules,
      timeout: .seconds(timeout),
    )

    var output = try await send(request, control: control, client: client)
    output["source_transaction_id"] = .string(id.uuidString)
    output["removed_content_encoding"] = .bool(edited.removedContentEncoding)
    return .object(output)
  }

  func send(
    _ request: ReplayRequest,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> [String: JSONValue] {
    let outcome: ReplayOutcome
    do {
      outcome = try await control.replay(request, client: client)
    } catch {
      throw ToolFailure(message: error.message)
    }

    let shown = outcome.refresh?.resentTransactionID ?? request.transactionID
    let capture = await capturedTransaction(shown, waitingUpTo: outcome.completed ? .seconds(2) : .zero)
    let redactor = await Redactor(policy: snapshots.redaction())
    var output: [String: JSONValue] = [
      "transaction_id": .string(shown.uuidString),
      "approval": .string(outcome.approval.rawValue),
      "completed": .bool(outcome.completed),
      "applied_space_rules": .bool(request.appliesRules),
      "transaction": capture.map { Self.summary($0, redactor: redactor) } ?? .null,
      "note": .string(
        capture == nil
          ? "Lens hasn't captured the request yet (or the capture filter excludes its host). "
            + "Call get_transaction with transaction_id later."
          : "Call get_transaction with transaction_id for the response headers and body."
      ),
    ]
    if !outcome.savedVariables.isEmpty {
      output["saved_variables"] = .array(outcome.savedVariables.map(JSONValue.string))
    }
    if let refresh = outcome.refresh {
      var described: [String: JSONValue] = [
        "request_id": refresh.requestID.map { .string($0.uuidString) } ?? .null,
        "kind": .string(refresh.requestID == nil ? "oauth2" : "request"),
        "transaction_id": refresh.transactionID.map { .string($0.uuidString) } ?? .null,
        "first_transaction_id": .string(request.transactionID.uuidString),
        "sent_again": .bool(refresh.resentTransactionID != nil),
      ]
      if let login = refresh.login {
        described["login_request_id"] = .string(login.requestID.uuidString)
        described["login_transaction_id"] = login.transactionID.map { .string($0.uuidString) } ?? .null
      }
      if let note = refresh.note {
        described["note"] = .string(note)
      }
      output["refresh"] = .object(described)
    }
    return output
  }

  private func capturedTransaction(_ id: UUID, waitingUpTo limit: Duration) async -> TransactionSnapshot? {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: limit)
    while true {
      if let found = await snapshots.snapshot().transactions.first(where: { $0.id == id }) {
        return found
      }
      guard clock.now < deadline else { return nil }
      do {
        try await Task.sleep(for: min(pollInterval, deadline - clock.now))
      } catch {
        return nil
      }
    }
  }
}
