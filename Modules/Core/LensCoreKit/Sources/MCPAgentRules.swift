import Foundation
import Observation

@MainActor
@Observable
public final class MCPAgentRules {
  public struct Entry: Codable, Equatable {
    public enum Kind: String, Codable {
      case breakpoint
      case mapLocal
      case rewrite
    }

    public let ruleID: UUID
    public let spaceID: UUID
    public let kind: Kind
    public let createdAt: Date
    public let client: String
  }

  private static let key = "mcp.agentRules"

  public private(set) var entries: [Entry]
  @ObservationIgnored private let defaults: UserDefaults

  public init(defaults: UserDefaults) {
    self.defaults = defaults
    entries = defaults.data(forKey: Self.key)
      .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
  }

  public func contains(_ ruleID: UUID) -> Bool {
    entries.contains { $0.ruleID == ruleID }
  }

  public func ruleIDs(inSpace spaceID: UUID) -> Set<UUID> {
    Set(entries.filter { $0.spaceID == spaceID }.map(\.ruleID))
  }

  public func record(_ ruleID: UUID, kind: Entry.Kind, spaceID: UUID, client: String, at date: Date = .now) {
    guard !contains(ruleID) else { return }
    entries.append(Entry(ruleID: ruleID, spaceID: spaceID, kind: kind, createdAt: date, client: client))
    save()
  }

  public func remove(_ ruleID: UUID) {
    entries.removeAll { $0.ruleID == ruleID }
    save()
  }

  public func retain(only ruleIDs: Set<UUID>, inSpace spaceID: UUID) {
    let before = entries.count
    entries.removeAll { $0.spaceID == spaceID && !ruleIDs.contains($0.ruleID) }
    if entries.count != before {
      save()
    }
  }

  private func save() {
    defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
  }
}

@MainActor
@Observable
public final class MCPActivityLog {
  public struct Entry: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let date: Date
    public let client: String
    public let action: String
    public let failure: String?
  }

  public static let capacity = 200

  public private(set) var entries: [Entry] = []
  @ObservationIgnored private var listeners: [UUID: AsyncStream<[Entry]>.Continuation] = [:]

  public init() {
  }

  public func updates() -> AsyncStream<[Entry]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [Entry].self)
    let id = UUID()
    listeners[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.listeners[id] = nil }
    }
    continuation.yield(entries)
    return stream
  }

  public func record(client: String, action: String, failure: String? = nil, at date: Date = .now) {
    entries.insert(Entry(id: UUID(), date: date, client: client, action: action, failure: failure), at: 0)
    if entries.count > Self.capacity {
      entries.removeLast(entries.count - Self.capacity)
    }
    for listener in listeners.values {
      listener.yield(entries)
    }
  }
}
