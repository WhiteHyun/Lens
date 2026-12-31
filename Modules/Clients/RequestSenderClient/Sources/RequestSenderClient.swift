import Dependencies
import DependenciesMacros
import Foundation
import LensFoundation

@DependencyClient
public struct RequestSenderClient: Sendable {
  public var send: @MainActor @Sendable (
    _ request: RepeatableRequest,
    _ appliesRules: Bool,
    _ transactionID: UUID,
  ) async -> String?
  public var response: @MainActor @Sendable (_ transactionID: UUID) async -> CapturedResponse? = { _ in nil }
  public var cancel: @MainActor @Sendable (_ transactionID: UUID) -> Void
}

extension RequestSenderClient: TestDependencyKey {
  public static let testValue: RequestSenderClient = .init()
}

extension DependencyValues {
  public var requestSender: RequestSenderClient {
    get { self[RequestSenderClient.self] }
    set { self[RequestSenderClient.self] = newValue }
  }
}
