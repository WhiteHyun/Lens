import Foundation
import LensDatabase
import Observation
import ProxyEngine

nonisolated struct TeamCursor: Codable, Equatable {
  let session: UUID
  let rule: UUID
  let revision: Int
  let offset: Int
}

@MainActor @Observable
final class TeamCursors {
  private struct Peer {
    let position: TeamCursor
    let expires: ContinuousClock.Instant
  }

  let session: UUID = .init()
  private var peers: [UUID: Peer] = [:]
  private var local: (rule: UUID, offset: Int)?
  private var connection: UUID?
  var connected = false

  func select(rule: UUID, offset: Int?) {
    if let offset {
      local = (rule, offset)
    } else if local?.rule == rule {
      local = nil
    }
  }

  func outgoing(model: TeamSpaceModel) -> TeamCursor? {
    guard
      model.live, !model.offline, let local, let state = model.state, state.role != .viewer,
      let saved = state.document?.mapLocal.first(where: { $0.id == local.rule }),
      let current = model.draft.mapLocal.first(where: { $0.id == local.rule }),
      saved.responseBody == current.responseBody,
      (0 ... (saved.responseBody?.utf16.count ?? 0)).contains(local.offset)
    else { return nil }
    return TeamCursor(session: session, rule: local.rule, revision: state.revision, offset: local.offset)
  }

  func receive(_ cursor: TeamCursor, now: ContinuousClock.Instant = .now) {
    guard cursor.session != session, cursor.revision > 0 else { return }
    if cursor.offset == -1 {
      peers.removeValue(forKey: cursor.session)
    } else if (0 ... 4_194_304).contains(cursor.offset), peers.count < 32 || peers[cursor.session] != nil {
      peers[cursor.session] = Peer(position: cursor, expires: now.advanced(by: .seconds(6)))
    }
  }

  func expire(now: ContinuousClock.Instant = .now) {
    if peers.values.contains(where: { $0.expires <= now }) {
      peers = peers.filter { $0.value.expires > now }
    }
  }

  func offsets(rule: UUID, model: TeamSpaceModel) -> [Int] {
    guard
      model.live, !model.offline, let state = model.state,
      let saved = state.document?.mapLocal.first(where: { $0.id == rule }),
      let current = model.draft.mapLocal.first(where: { $0.id == rule }),
      saved.responseBody == current.responseBody
    else { return [] }
    let count = saved.responseBody?.utf16.count ?? 0
    return peers.values.compactMap { peer -> Int? in
      let point = peer.position
      guard point.rule == rule, point.revision == state.revision, point.offset <= count else { return nil }
      return point.offset
    }.sorted()
  }

  func connect(room: UUID?, model: TeamSpaceModel) async {
    let id = UUID()
    connection = id
    connected = false
    peers.removeAll()
    guard let room else { return }
    while !Task.isCancelled, connection == id, model.state?.cursorRoom == room {
      do {
        try await model.client.shareCursors(room, read: {
          guard self.connection == id, model.state?.cursorRoom == room else { return nil }
          self.connected = true
          self.expire()
          return self.outgoing(model: model)
        }, receive: { cursor in
          guard self.connection == id, model.state?.cursorRoom == room else { return }
          self.receive(cursor)
        })
      } catch {
        if Task.isCancelled {
          return
        }
      }
      guard connection == id else { return }
      connected = false
      peers.removeAll()
      try? await Task.sleep(for: .seconds(5))
    }
  }
}
