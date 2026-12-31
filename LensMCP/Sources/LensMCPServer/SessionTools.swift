import Foundation
import LensMCPProtocol
import ProxyEngine

extension MCPToolbox {
  static let fullToolSetOffMessage = """
    This tool is in Lens's full tool set, which is turned off. Ask the user to turn on "Full tool set" in \
    Lens › Settings › MCP, then call the tool again.
    """

  func requireFullToolSet() async throws(ToolFailure) {
    guard let control else { return }
    guard await control.isFullToolSetEnabled() else { throw ToolFailure(message: Self.fullToolSetOffMessage) }
  }

  func listSessions() async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let list = await control.sessions()
    let output: JSONValue = [
      "space": .string(list.spaceName),
      "recording": list.recording.map(Self.json) ?? .null,
      "sessions": .array(list.sessions.map(Self.json)),
      "note": .string(
        "Pass a session's id as session_id to list_transactions, summarize_traffic, get_transaction, "
          + "get_websocket_messages or export_curl to read its traffic."
      ),
    ]
    return ToolResult(texts: [output.encoded()])
  }

  func sessionTransactions(_ id: UUID) async throws(ToolFailure) -> [TransactionSnapshot] {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    do {
      return try await control.sessionTransactions(id: id)
    } catch {
      throw ToolFailure(message: error.message)
    }
  }

  func snapshotSelection(_ arguments: ToolArguments) async throws(ToolFailure) -> (ids: [UUID], unchecked: [UUID]) {
    let selection = try Selection(arguments, byDevice: false)
    let snapshot = await snapshots.snapshot()
    let redactor = Redactor(policy: snapshot.redaction)
    var ids = [UUID]()
    var unchecked = [UUID]()
    for transaction in try selection.window(in: snapshot.transactions) {
      switch selection.answer(transaction, redactor: redactor) {
      case .met: ids.append(transaction.id)
      case .unfinished: unchecked.append(transaction.id)
      case .notMet: break
      }
    }
    guard !ids.isEmpty else {
      var message = "No captured transactions match, so there is nothing to save."
      if !unchecked.isEmpty {
        let count = unchecked.count == 1 ? "1 transaction" : "\(unchecked.count) transactions"
        message += " A regular expression in the filter ran past its time limit on \(count), which may match. "
          + Self.uncheckedAdvice
      }
      throw ToolFailure(message: message)
    }
    return (ids, unchecked.reversed())
  }

  static func sessionMetadata(_ arguments: ToolArguments) throws(ToolFailure) -> SessionMetadata {
    try SessionMetadata(
      name: arguments.string("name"),
      tags: arguments.strings("tags") ?? [],
      environment: arguments.string("environment"),
      device: arguments.string("device"),
      notes: arguments.string("notes"),
    )
  }

  static func json(_ session: SessionSummary) -> JSONValue {
    [
      "id": .string(session.id.uuidString),
      "name": .string(session.name),
      "kind": .string(session.kind.rawValue),
      "started_at": .string(timestamp(session.startedAt)),
      "completed_at": session.completedAt.map { .string(timestamp($0)) } ?? .null,
      "transactions": .integer(session.transactionCount),
      "tags": .array(session.tags.map(JSONValue.string)),
      "environment": session.environment.map(JSONValue.string) ?? .null,
      "device": session.device.map(JSONValue.string) ?? .null,
      "notes": session.notes.map(JSONValue.string) ?? .null,
      "rules": .integer(session.ruleCount),
      "pinned": .bool(session.isPinned),
    ]
  }
}
