import Dependencies
import DependenciesMacros
import Foundation
import ProxyEngine

public struct BreakpointAnswer: Equatable, Identifiable, Sendable {
  public enum Kind: Equatable, Sendable {
    case drop
    case resume(BreakpointInterception)
    case resumeUnchanged
  }

  public let id: UUID
  public let kind: Kind

  public init(id: UUID, kind: Kind) {
    self.id = id
    self.kind = kind
  }
}

@DependencyClient
public struct BreakpointQueueClient: Sendable {
  public var answer: @MainActor @Sendable (_ answers: [BreakpointAnswer]) -> Void
}

extension BreakpointQueueClient: TestDependencyKey {
  public static let testValue: BreakpointQueueClient = .init()
}

extension DependencyValues {
  public var breakpointQueue: BreakpointQueueClient {
    get { self[BreakpointQueueClient.self] }
    set { self[BreakpointQueueClient.self] = newValue }
  }
}
