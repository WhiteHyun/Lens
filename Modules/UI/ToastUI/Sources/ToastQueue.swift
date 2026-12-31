import Foundation

public nonisolated struct Toast: Identifiable, Equatable, Sendable {
  public enum Kind: Sendable {
    case success
    case failure
    case info
  }

  public enum Topic: Sendable {
    case capture
    case copied
    case savedToCollection
    case inspectedHosts
    case removedTraffic
    case deletedRules
    case deletedSavedRequests
    case changedSessions
  }

  public let id: UUID
  public var kind: Kind
  public var topic: Topic?
  public var message: String
  public var actionTitle: String?

  public init(
    _ message: String,
    kind: Kind = .success,
    topic: Topic? = nil,
    actionTitle: String? = nil,
    id: UUID = UUID(),
  ) {
    self.id = id
    self.kind = kind
    self.topic = topic
    self.message = message
    self.actionTitle = actionTitle
  }

  func isSameNotice(as other: Toast) -> Bool {
    guard kind == other.kind else { return false }
    return message == other.message || topic != nil && topic == other.topic
  }
}

public nonisolated struct ToastQueue: Equatable, Sendable {
  public static let lifetime: TimeInterval = 5
  public static let maxVisible = 3

  public struct Entry: Equatable, Sendable {
    public var toast: Toast
    public var remaining: TimeInterval
    public var repeats = 0
  }

  public private(set) var entries: [Entry] = []
  public private(set) var isPaused = false

  public init() {
  }

  public var toasts: [Toast] {
    entries.map(\.toast)
  }

  @discardableResult
  public mutating func show(_ toast: Toast) -> Toast.ID {
    if let index = entries.firstIndex(where: { $0.toast.isSameNotice(as: toast) }) {
      let wasInFront = index == entries.indices.last
      var entry = entries.remove(at: index)
      entry.remaining = Self.lifetime
      entry.toast.message = toast.message
      entry.toast.actionTitle = toast.actionTitle
      if wasInFront {
        entry.repeats += 1
      }
      entries.append(entry)
      return entry.toast.id
    }
    entries.append(Entry(toast: toast, remaining: Self.lifetime))
    if entries.count > Self.maxVisible {
      entries.removeFirst(entries.count - Self.maxVisible)
    }
    return toast.id
  }

  public mutating func dismiss(_ id: Toast.ID) {
    entries.removeAll { $0.toast.id == id }
  }

  public mutating func setPaused(_ paused: Bool) {
    isPaused = paused
  }

  public mutating func tick(_ elapsed: TimeInterval) {
    guard !isPaused else { return }
    for index in entries.indices {
      entries[index].remaining -= elapsed
    }
    entries.removeAll { $0.remaining <= 0 }
  }
}
