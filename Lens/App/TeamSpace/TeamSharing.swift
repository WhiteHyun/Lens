import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine

nonisolated struct TeamInvite: Equatable, Codable {
  let token: String

  init?(_ url: URL) {
    let prefix = "lens://team/join#"
    guard url.absoluteString.hasPrefix(prefix) else { return nil }
    let value = String(url.absoluteString.dropFirst(prefix.count))
    guard value.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
    token = value
  }

  init?(in text: String) {
    guard let match = text.firstMatch(of: #/lens://team/join#([0-9a-f]{64})(?![0-9A-Za-z])/#) else { return nil }
    token = String(match.1)
  }

  var link: String {
    "lens://team/join#\(token)"
  }

  struct Preview: Decodable {
    let id: UUID
    let name: String
    let role: TeamState.Role
    let expires: TimeInterval
    let owner: String?
  }
}

nonisolated struct TeamRevision: Decodable, Identifiable {
  let revision: Int
  let author: UUID?
  let saved: TimeInterval?
  var id: Int {
    revision
  }
}

extension TeamSpaceModel {
  private struct Receipt: Decodable { let id: UUID }
  private struct Confirmation: Encodable { let name: String }
  private struct InvitationRole: Encodable { let role: String }

  func invite(editor: Bool) async throws -> TeamInvite {
    guard let state, state.role == .owner else { throw TeamSpaceClient.Failure.denied }
    return try await client.call(
      "invite_create",
      team: state.id,
      payload: InvitationRole(role: editor ? "editor" : "viewer"),
    )
  }

  func cancelInvite() async throws {
    guard let state, state.role == .owner else { throw TeamSpaceClient.Failure.denied }
    let _: Receipt = try await client.call("invite_revoke", team: state.id)
  }

  func previewInvite(_ invite: TeamInvite) async throws -> TeamInvite.Preview {
    try await client.call("invite_preview", payload: invite)
  }

  func join(_ invite: TeamInvite, preview: TeamInvite.Preview) async throws {
    guard !dirty, incoming == nil else { throw TeamSpaceClient.Failure.stale }
    let receipt: Receipt = try await client.call("invite_accept", payload: invite)
    guard receipt.id == preview.id else { throw TeamSpaceClient.Failure.invalid }
    try await select(receipt.id)
    AppTelemetry.record(.teamJoined)
  }

  func transfer(to member: UUID) async throws {
    guard let state, state.role == .owner, !dirty, incoming == nil else { throw TeamSpaceClient.Failure.stale }
    let payload = TeamSpaceClient.Member(userID: member, role: "owner")
    let _: Receipt = try await client.call("transfer", team: state.id, payload: payload)
    try await select(state.id)
  }

  func removeTeam(named name: String?) async throws {
    guard let state, !dirty, incoming == nil else { throw TeamSpaceClient.Failure.stale }
    if let name {
      guard state.role == .owner, name == state.name else { throw TeamSpaceClient.Failure.invalid }
      let _: Receipt = try await client.call(
        "delete",
        team: state.id,
        payload: Confirmation(name: name),
        revision: state.revision,
      )
    } else {
      guard state.role != .owner else { throw TeamSpaceClient.Failure.denied }
      let _: Receipt = try await client.call("leave", team: state.id)
    }
    try forgetTeam(state.id)
  }

  func history() async throws -> [TeamRevision] {
    guard let state, state.role != .viewer else { throw TeamSpaceClient.Failure.denied }
    return try await client.call("history", team: state.id)
  }

  func restoreDraft(_ revision: TeamRevision) async throws {
    guard let state, state.role != .viewer, !dirty, incoming == nil else { throw TeamSpaceClient.Failure.stale }
    let document: TeamDocument = try await client.call("past_draft", team: state.id, version: revision.revision)
    guard self.state?.id == state.id, self.state?.revision == state.revision else { throw TeamSpaceClient.Failure.stale }
    try document.validate(publishing: false)
    live = false
    draft = document
    try checkpoint()
  }
}

extension TeamDocument {
  nonisolated var needsCredentialReview: Bool {
    func flagged(_ value: String?) -> Bool {
      guard let value else { return false }
      let literal = value.replacing(/\{\{[a-zA-Z0-9_.-]+\}\}/, with: "")
      return literal.range(
        of: #"(?i)(bearer\s+\S+|://[^/\s]+:[^/\s]+@|(?:password|passwd|token|secret|api[_-]?key|session[_-]?id|signature|auth)["']?\s*[:=]\s*\S+)"#,
        options: .regularExpression,
      ) != nil
    }
    for collection in collections where (collection.headers ?? []).contains(where: { flagged($0.name + ":" + $0.value) }) {
      return true
    }
    for request in collections.flatMap(\.requests) {
      if flagged(request.url) || flagged(request.body) || request.headers.contains(where: { flagged($0.name + ":" + $0.value) }) {
        return true
      }
    }
    if breakpoints.contains(where: { flagged($0.matchPattern) }) || rewrite.contains(where: { flagged($0.matchPattern) }) {
      return true
    }
    for rule in mapLocal {
      if
        flagged(rule.matchPattern) || flagged(rule.responseBody) || rule.responseHeaders
          .contains(where: { flagged($0 + ":" + $1) }) {
        return true
      }
    }
    return rewrite.flatMap(\.actions)
      .contains { flagged($0.headerName + ":" + $0.headerValue) || flagged($0.bodyContent) || flagged($0.replaceString) }
  }
}

extension TeamDocument {
  nonisolated var reviewSummary: String {
    var sections = [String]()
    func lines(_ values: [String?]) -> String {
      values.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n")
    }
    func match(_ method: String?, _ pattern: String?) -> String {
      "\(method ?? "*") \(pattern ?? "*")"
    }
    for rule in mapLocal {
      let headers = rule.responseHeaders.map { "\($0): \($1)" }
      sections.append(lines([rule.name, match(rule.matchMethod, rule.matchPattern), "\(rule.statusCode)"]
          + headers + [rule.responseBody]))
    }
    for rule in breakpoints {
      sections.append(lines([rule.name, match(rule.matchMethod, rule.matchPattern)]))
    }
    for rule in rewrite {
      let actions = rule.actions.map {
        lines([$0.headerName, $0.headerValue, $0.findPattern, $0.replaceString, $0.bodyContent])
      }
      sections.append(lines([rule.name, match(rule.matchMethod, rule.matchPattern)] + actions))
    }
    for collection in collections {
      sections.append(lines([collection.name] + (collection.headers ?? []).map { "\($0.name): \($0.value)" }))
      for request in collection.requests {
        let headers = request.headers.map { "\($0.name): \($0.value)" }
        sections.append(lines([request.name, match(request.method, request.url)] + headers + [request.body]))
      }
    }
    return sections.joined(separator: "\n\n")
  }
}
