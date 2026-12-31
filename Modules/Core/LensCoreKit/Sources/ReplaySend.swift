import Foundation
import LensFoundation
import LensMCPServer

@MainActor
public enum ReplaySend {
  public static func sender(through core: any CoreClient) -> @MainActor (ReplayRequest) async -> String? {
    { request in
      let repeatable = RepeatableRequest(
        id: request.transactionID,
        source: .new,
        name: "\(request.method) \(request.url.path)",
        method: request.method,
        urlString: request.url.absoluteString,
        headers: request.headers.map { OrderedRequestHeader(name: $0.0, value: $0.1) },
        body: request.body,
      )
      return await core.sendRequest(
        repeatable,
        appliesRules: request.appliesRules,
        transactionID: request.transactionID,
      )
    }
  }

  public static func run(
    _ request: ReplayRequest,
    sender: @escaping @MainActor (ReplayRequest) async -> String?,
  ) async throws(ControlFailure) -> Bool {
    let race = FirstResult<String?>()
    let finished: String?? = await withCheckedContinuation { continuation in
      race.continuation = continuation
      let timer = Task {
        try? await Task.sleep(for: request.timeout)
        race.finish(nil)
      }
      Task {
        let failure = await sender(request)
        timer.cancel()
        race.finish(.some(failure))
      }
    }
    guard case let .some(failure) = finished else { return false }
    if let failure {
      throw ControlFailure("Lens couldn't send the request: \(failure)")
    }
    return true
  }
}

@MainActor
private final class FirstResult<Value: Sendable> {
  var continuation: CheckedContinuation<Value?, Never>?

  func finish(_ value: Value?) {
    continuation?.resume(returning: value)
    continuation = nil
  }
}
