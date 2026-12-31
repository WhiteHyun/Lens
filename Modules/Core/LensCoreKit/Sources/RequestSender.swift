import Foundation
import LensFoundation
import ProxyEngine
import RequestSenderClient

@MainActor
public protocol RequestSending: AnyObject {
  func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String?
}

extension RequestSending {
  public func sendRequest(_ request: RepeatableRequest, appliesRules: Bool) async -> String? {
    await sendRequest(request, appliesRules: appliesRules, transactionID: UUID())
  }

  public func sendRequest(_ request: RepeatableRequest) async -> String? {
    await sendRequest(request, appliesRules: true)
  }
}

@MainActor
public final class RequestSender: RequestSending {
  public struct ProxyConnection {
    public let endpoint: ProxyEndpoint
    public let certificateDER: Data?

    public init(endpoint: ProxyEndpoint, certificateDER: Data?) {
      self.endpoint = endpoint
      self.certificateDER = certificateDER
    }
  }

  public var connectionProvider: (@MainActor () async throws -> ProxyConnection)?
  private let trafficStore: TrafficStore

  public init(trafficStore: TrafficStore) {
    self.trafficStore = trafficStore
  }

  @discardableResult
  public func repeatRequest(_ transaction: HttpTransaction) async -> String? {
    await sendRequest(RepeatableRequest(from: transaction))
  }

  public func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String? {
    guard let url = request.url else { return Self.invalidURL }
    return await sendRequest(
      method: request.method,
      url: url,
      headers: request.requestHeaderPairs,
      body: request.body,
      appliesRules: appliesRules,
      transactionID: transactionID,
    )
  }

  public func sendRequest(
    method: String,
    url: URL,
    headers: [(String, String)],
    body: Data?,
    appliesRules: Bool,
    transactionID: UUID = UUID(),
  ) async -> String? {
    guard let connectionProvider else { return "Start Lens’s proxy before sending requests." }
    guard !Task.isCancelled else { return Self.cancelled }
    let failure: String? = await withTaskCancellationHandler {
      do {
        let connection = try await connectionProvider()
        try await ProxyRequestClient.send(
          url: url,
          method: method,
          headers: headers,
          body: body,
          proxy: connection.endpoint,
          certificateDER: connection.certificateDER,
          appliesRules: appliesRules,
          transactionID: transactionID,
        )
        return nil
      } catch {
        return Self.failure(for: error)
      }
    } onCancel: { [trafficStore] in
      Task { @MainActor in trafficStore.recordCancellation(of: transactionID) }
    }
    return Task.isCancelled ? Self.cancelled : failure
  }

  // Foundation: has no text for a `URLError` it didn't make itself.
  private static func failure(for error: any Error) -> String {
    guard let error = error as? URLError else { return englishDescription(of: error) }
    return switch error.code {
    case .badURL: invalidURL
    default: FailureReason(error).englishSentence ?? englishDescription(of: error)
    }
  }

  private static let invalidURL = "Enter a valid HTTP or HTTPS URL."

  private static let cancelled = "The request was cancelled."
}

extension RequestSenderClient {
  @MainActor
  public init(sender: any RequestSending) {
    self.init(
      send: { request, appliesRules, transactionID in
        await sender.sendRequest(request, appliesRules: appliesRules, transactionID: transactionID)
      },
      response: { _ in nil },
      cancel: { _ in },
    )
  }
}
