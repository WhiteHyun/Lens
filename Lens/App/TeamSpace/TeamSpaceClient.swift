import Foundation
import LensDatabase
import LensFoundation

nonisolated struct TeamState: Codable, Identifiable {
  enum Role: String, Codable { case owner, editor, viewer }
  struct Member: Codable, Identifiable {
    let id: UUID
    let role: Role
  }

  let id: UUID
  let name: String
  let role: Role
  let revision: Int
  let latest: Int
  let document: TeamDocument?
  let members: [Member]?
  var people: [Person]?
  var textRuns: [String: TeamTextSequence.Layout]?
  var cursorRoom: UUID?
}

extension TeamState {
  nonisolated init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    id = try fields.decode(UUID.self, forKey: .id)
    name = try fields.decode(String.self, forKey: .name)
    role = try fields.decode(Role.self, forKey: .role)
    revision = try fields.decode(Int.self, forKey: .revision)
    latest = try fields.decode(Int.self, forKey: .latest)
    document = try fields.decodeIfPresent(TeamDocument.self, forKey: .document)
    members = try fields.decodeIfPresent([Member].self, forKey: .members)
    people = try? fields.decode([Person].self, forKey: .people)
    cursorRoom = try fields.decodeIfPresent(UUID.self, forKey: .cursorRoom)
    textRuns = try? fields.decode([String: TeamTextSequence.Layout].self, forKey: .textRuns)
  }
}

@MainActor
struct TeamSpaceClient {
  let user: UUID
  let session: AuthSessionStore
  var configuration: () throws -> SupabaseAuthConfiguration = { try SupabaseAuthConfiguration.resolve() }
  var send: (URLRequest) async throws -> (Data, URLResponse) = { try await transport.data(for: $0) }
  private static let transport: URLSession = .init(configuration: .ephemeral)

  nonisolated enum Failure: CatalogError {
    case denied
    case stale
    case invalid
    case unavailable
    case invalidInvite
    case alreadyMember

    func description(in locale: Locale) -> String {
      switch self {
      case .denied:
        catalogText("This account no longer has access. Check your membership and sign in again.", in: locale)
      case .stale:
        catalogText("Someone saved a newer draft. Review their changes before publishing.", in: locale)
      case .invalid:
        catalogText("Check the draft and member ID. Lens couldn’t save this change.", in: locale)
      case .unavailable:
        catalogText("Team Spaces couldn’t connect. Your applied version is still available on this Mac.", in: locale)
      case .invalidInvite:
        catalogText("This invite link is invalid, expired or already used. Ask the owner for a new link.", in: locale)
      case .alreadyMember:
        catalogText("You already belong to this team. It’s among your Spaces.", in: locale)
      }
    }
  }

  struct Draft: Encodable {
    let document: TeamDocument
    let textRuns: TeamTextStore.Layouts
  }

  struct Create: Encodable { let name: String; let document: TeamDocument }
  struct Member: Encodable { let userID: UUID; let role: String }
  private struct Request<Payload: Encodable>: Encodable {
    let action: String
    let team: UUID?
    let payload: Payload?
    let expectedRevision: Int?
    let releaseNumber: Int?

    enum CodingKeys: String, CodingKey {
      case action
      case team
      case payload
      case expectedRevision = "expected_revision"
      case releaseNumber = "release_number"
    }
  }

  private func token() async throws -> String {
    if case .offline = session.state {
      throw URLError(.notConnectedToInternet)
    }
    let token = try await session.accessToken()
    try checkAccount()
    return token
  }

  private func checkAccount() throws {
    try Task.checkCancellation()
    guard case let .authenticated(identity) = session.state, identity.userID == user else { throw CancellationError() }
  }

  func call<Response: Decodable>(
    _ action: String,
    team: UUID? = nil,
    payload: (any Encodable)? = nil,
    revision: Int? = nil,
    version: Int? = nil,
  ) async throws -> Response {
    let config = try configuration()
    var request = URLRequest(url: config.baseURL.appending(path: "rest/v1/rpc/lens_team_space"))
    request.httpMethod = "POST"
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = 15
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
    let accessToken = try await token()
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    func encode(_ body: some Encodable) throws -> Data {
      try JSONEncoder().encode(Request(
        action: action,
        team: team,
        payload: body,
        expectedRevision: revision,
        releaseNumber: version,
      ))
    }
    if let payload {
      request.httpBody = try encode(payload)
    } else {
      request.httpBody = try encode([String: String]())
    }
    var (data, response) = try await send(request)
    try checkAccount()
    if (response as? HTTPURLResponse)?.statusCode == 401 {
      let refreshed = try await session.refreshAfterUnauthorized(rejectedAccessToken: accessToken)
      try checkAccount()
      request.setValue("Bearer \(refreshed)", forHTTPHeaderField: "Authorization")
      (data, response) = try await send(request)
    }
    try checkAccount()
    guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
    if http.statusCode == 403 {
      throw Failure.denied
    }
    if !(200 ... 299).contains(http.statusCode) {
      let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      if let message = error?["message"] as? String {
        if message == "invalid_invite" {
          throw Failure.invalidInvite
        }
        if message == "already_member" {
          throw Failure.alreadyMember
        }
      }
      if error?["code"] as? String == "40001" {
        throw Failure.stale
      }
      throw http.statusCode == 400 ? Failure.invalid : Failure.unavailable
    }
    return try JSONDecoder().decode(Response.self, from: data)
  }

  func watch(_ team: UUID, changed: @escaping @MainActor () async -> Void) async throws {
    let id = team.uuidString.lowercased()
    let changes = [["event": "UPDATE", "schema": "public", "table": "lens_team_changes", "filter": "team=eq.\(id)"]]
    try await listen(topic: "realtime:team-\(id)", config: ["postgres_changes": changes], changed: changed)
  }

  func shareCursors(
    _ room: UUID,
    read: @escaping @MainActor () -> TeamCursor?,
    receive: @escaping @MainActor (TeamCursor) -> Void,
  ) async throws {
    try await listen(
      topic: "realtime:lens-edit-\(room.uuidString.lowercased())",
      config: ["private": true, "broadcast": ["ack": false, "self": false]],
      read: read,
      receive: receive,
      changed: {
      },
    )
  }

  private func listen(
    topic: String,
    config options: [String: Any],
    read: (@MainActor () -> TeamCursor?)? = nil,
    receive: (@MainActor (TeamCursor) -> Void)? = nil,
    changed: @escaping @MainActor () async -> Void,
  ) async throws {
    let config = try configuration()
    guard var components = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else { throw Failure.unavailable }
    components.scheme = components.scheme == "https" ? "wss" : "ws"
    components.path = "/realtime/v1/websocket"
    components.queryItems = [
      URLQueryItem(name: "apikey", value: config.publishableKey),
      URLQueryItem(name: "vsn", value: "1.0.0"),
    ]
    guard let url = components.url else { throw Failure.unavailable }
    let socket = Self.transport.webSocketTask(with: url)
    let subscription: [String: Any] = try await [
      "topic": topic,
      "event": "phx_join",
      "ref": "1",
      "payload": ["access_token": token(), "config": options] as [String: Any],
    ]
    let message = try String(decoding: JSONSerialization.data(withJSONObject: subscription), as: UTF8.self)
    socket.resume()
    defer { socket.cancel(with: .normalClosure, reason: nil) }
    try await withTaskCancellationHandler {
      try await socket.send(.string(message))
      let heartbeat = Task {
        while !Task.isCancelled {
          try await Task.sleep(for: .seconds(20))
          try await socket.send(.string(#"{"topic":"phoenix","event":"heartbeat","payload":{},"ref":"2"}"#))
        }
      }
      var sender: Task<Void, Never>?
      defer { heartbeat.cancel(); sender?.cancel() }
      while !Task.isCancelled {
        let frame = try await socket.receive()
        guard
          case let .string(text) = frame,
          let event = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { continue }
        let kind = event["event"] as? String
        let payload = event["payload"] as? [String: Any]
        if kind == "phx_error" || kind == "phx_close" || payload?["status"] as? String == "error" {
          throw Failure.unavailable
        }
        if
          kind == "broadcast", let receive, event["topic"] as? String == topic,
          payload?["event"] as? String == "caret", let body = payload?["payload"] as? [String: Any],
          let bytes = try? JSONSerialization.data(withJSONObject: body),
          let position = try? JSONDecoder().decode(TeamCursor.self, from: bytes) {
          receive(position)
        }
        let joined = kind == "phx_reply" && event["ref"] as? String == "1" && payload?["status"] as? String == "ok"
        if joined, let read, sender == nil {
          sender = Task {
            do { try await sendCarets(socket, topic: topic, read: read) }
            catch { socket.cancel(with: .goingAway, reason: nil) }
          }
        }
        let subscribed = kind == "system" && event["topic"] as? String == topic
          && payload?["extension"] as? String == "postgres_changes" && payload?["status"] as? String == "ok"
        if joined || subscribed || kind == "postgres_changes" {
          await changed()
        }
      }
    } onCancel: {
      socket.cancel(with: .goingAway, reason: nil)
    }
  }

  private func sendCarets(
    _ socket: URLSessionWebSocketTask,
    topic: String,
    read: @escaping @MainActor () -> TeamCursor?,
  ) async throws {
    var previous: TeamCursor?
    var tick = 0
    while !Task.isCancelled {
      try checkAccount()
      let current = read()
      if current != previous || tick >= 12 {
        if let point = current ?? previous {
          let body: [String: Any] = [
            "session": point.session.uuidString,
            "rule": point.rule.uuidString,
            "revision": point.revision,
            "offset": current?.offset ?? -1,
          ]
          let frame: [String: Any] = [
            "topic": topic,
            "event": "broadcast",
            "ref": "3",
            "payload": ["type": "broadcast", "event": "caret", "payload": body] as [String: Any],
          ]
          let bytes = try JSONSerialization.data(withJSONObject: frame)
          try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
        }
        previous = current
        tick = 0
      }
      tick += 1
      try await Task.sleep(for: .milliseconds(150))
    }
  }
}
