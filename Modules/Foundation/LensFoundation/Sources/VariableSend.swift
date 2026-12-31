import Foundation
import ProxyEngine

public nonisolated struct CaptureResult: Equatable, Sendable, Codable {
  public let variable: String
  public let found: Bool

  public init(variable: String, found: Bool) {
    self.variable = variable
    self.found = found
  }
}

public nonisolated enum VariableSend {
  public struct Outcome: Equatable, Sendable {
    public var failure: String?
    public var found: [String: String]
    public var results: [CaptureResult]
    public var storeFailure: String?
    public var refresh: RefreshReport?
    public var transactionID: UUID?

    public init(
      failure: String?,
      found: [String: String] = [:],
      results: [CaptureResult] = [],
      storeFailure: String? = nil,
      refresh: RefreshReport? = nil,
      transactionID: UUID? = nil,
    ) {
      self.failure = failure
      self.found = found
      self.results = results
      self.storeFailure = storeFailure
      self.refresh = refresh
      self.transactionID = transactionID
    }
  }

  public static func run(
    _ request: RepeatableRequest,
    values: [String: String],
    send: (RepeatableRequest) async -> String?,
    response: () async -> CapturedResponse?,
  ) async -> Outcome {
    if let failure = await send(request.resolvingVariables(values)) {
      return Outcome(failure: failure)
    }
    let rules = request.captures.filter(\.isComplete)
    guard !rules.isEmpty else { return Outcome(failure: nil) }
    return await extract(rules, from: response())
  }

  public static func extract(_ rules: [VariableCapture], from response: CapturedResponse?) -> Outcome {
    var found = [String: String]()
    var results = [CaptureResult]()
    for rule in rules where rule.isComplete {
      let name = rule.variable.trimmingCharacters(in: .whitespaces)
      let value = response.flatMap(rule.value(in:))
      if let value {
        found[name] = value
      }
      results.append(CaptureResult(variable: name, found: value != nil))
    }
    return Outcome(failure: nil, found: found, results: results)
  }
}

nonisolated extension CapturedResponse {
  public init?(_ bodies: TrafficBodies) {
    let row = bodies.row
    guard row.connectionState == .completed || row.connectionState == .failed else { return nil }
    let headers = row.modifiedResponse?.headers ?? row.responseHeaders ?? []
    let body = row.modifiedResponse == nil ? bodies.responseBody : bodies.modifiedResponseBody
    func header(_ name: String) -> String? {
      headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }
    let decoded = HTTPBodyDecoder.inspect(
      bodyData: body,
      contentType: row.contentType,
      contentTypeHeader: header("Content-Type"),
      contentEncodingHeader: header("Content-Encoding"),
    )
    self.init(
      statusCode: row.modifiedResponse?.statusCode ?? row.statusCode,
      headers: headers.map { OrderedRequestHeader(name: $0.0, value: $0.1) },
      body: decoded?.renderableData ?? body,
    )
  }
}

extension CapturedResponse {
  @MainActor
  public static func awaiting(
    _ transactionID: UUID,
    from core: any CoreClient,
    upTo limit: Duration = .seconds(5),
  ) async -> CapturedResponse? {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: limit)
    while true {
      if let bodies = await core.bodies(for: transactionID), let response = CapturedResponse(bodies) {
        return response
      }
      guard clock.now < deadline else { return nil }
      do {
        try await Task.sleep(for: .milliseconds(50))
      } catch {
        return nil
      }
    }
  }
}
