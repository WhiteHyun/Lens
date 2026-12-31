import Foundation
import ProxyEngine

public nonisolated enum UnauthorizedRefresh {
  public struct Setting: Equatable, Sendable {
    public var requestID: UUID
    public var loginID: UUID?

    public init(requestID: UUID, loginID: UUID? = nil) {
      self.requestID = requestID
      self.loginID = loginID
    }

    public func names(_ id: UUID) -> Bool {
      requestID == id || loginID == id
    }
  }

  public struct Target: Equatable, Sendable {
    public let requestID: UUID
    public let loginID: UUID?
    public let collectionID: UUID

    public init(requestID: UUID, loginID: UUID? = nil, collectionID: UUID) {
      self.requestID = requestID
      self.loginID = loginID
      self.collectionID = collectionID
    }
  }

  public static func isUnauthorized(_ response: CapturedResponse?) -> Bool {
    response?.statusCode == 401
  }

  public static func target(forRequest requestID: UUID?, path: [UUID], settings: [UUID: Setting]) -> Target? {
    if let requestID, settings.values.contains(where: { $0.names(requestID) }) {
      return nil
    }
    for collectionID in path.reversed() {
      if let setting = settings[collectionID] {
        return Target(requestID: setting.requestID, loginID: setting.loginID, collectionID: collectionID)
      }
    }
    return nil
  }
}

public nonisolated struct RefreshReport: Equatable, Sendable, Codable {
  public enum Outcome: Equatable, Sendable, Codable {
    case resent
    case unchanged
    case notAllowed
    case missing
    case failed(String)
  }

  public struct Login: Equatable, Sendable, Codable {
    public var requestID: UUID
    public var requestName: String
    public var transactionID: UUID?

    public init(requestID: UUID, requestName: String, transactionID: UUID?) {
      self.requestID = requestID
      self.requestName = requestName
      self.transactionID = transactionID
    }
  }

  public var requestID: UUID?
  public var requestName: String
  public var firstTransactionID: UUID
  public var refreshTransactionID: UUID?
  public var login: Login?
  public var outcome: Outcome

  public init(
    requestID: UUID?,
    requestName: String,
    firstTransactionID: UUID,
    refreshTransactionID: UUID?,
    login: Login? = nil,
    outcome: Outcome,
  ) {
    self.requestID = requestID
    self.requestName = requestName
    self.firstTransactionID = firstTransactionID
    self.refreshTransactionID = refreshTransactionID
    self.login = login
    self.outcome = outcome
  }
}

public actor RefreshGate {
  public struct Key: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
      case request(UUID)
      case token(RequestAuth.OAuth2, spaceID: UUID?)
    }

    public let source: Source
    public let environmentID: UUID?

    public init(source: Source, environmentID: UUID?) {
      self.source = source
      self.environmentID = environmentID
    }

    public init(requestID: UUID, environmentID: UUID?) {
      self.init(source: .request(requestID), environmentID: environmentID)
    }
  }

  public enum Turn: Sendable {
    case run
    case finished
  }

  public static let shared: RefreshGate = .init()

  private var generations: [Key: Int] = [:]
  private var waiters: [Key: [CheckedContinuation<Turn, Never>]] = [:]

  public init() {
  }

  public func generation(of key: Key) -> Int {
    generations[key, default: 0]
  }

  public func begin(_ key: Key, seen: Int) async -> Turn {
    if waiters[key] != nil {
      return await withCheckedContinuation { waiters[key]?.append($0) }
    }
    guard generations[key, default: 0] == seen else { return .finished }
    waiters[key] = []
    return .run
  }

  func waitingCount(for key: Key) -> Int {
    waiters[key]?.count ?? 0
  }

  public func end(_ key: Key) {
    generations[key, default: 0] += 1
    for waiter in waiters.removeValue(forKey: key) ?? [] {
      waiter.resume(returning: .finished)
    }
  }

  public func handOver(_ key: Key) {
    guard var waiting = waiters.removeValue(forKey: key), !waiting.isEmpty else { return }
    let next = waiting.removeFirst()
    waiters[key] = waiting
    next.resume(returning: .run)
  }
}
