import Foundation
import FoundationModels
import ProxyEngine

struct TrafficAnalysis {
  private(set) var count = 0
  private(set) var failures = 0
  private(set) var duplicates = 0
  private(set) var nPlusOne = 0
  private(set) var errorCodes: [Int: Int] = [:]
  let median: Int?
  let p95: Int?

  init(_ traffic: [HttpTransaction]) {
    var durations = [Double]()
    for request in traffic where !request.isUninspectedTunnel {
      switch request.connectionState {
      case .completed, .failed, .webSocket: break
      case .connecting, .requestSent, .responseHeaderReceived, .breakpointed: continue
      }
      count += 1
      if request.connectionState == .failed {
        failures += 1
      } else if let status = request.statusCode, (400 ... 599).contains(status) {
        errorCodes[status, default: 0] += 1
      }
      if request.isDuplicate {
        duplicates += 1
      }
      if request.isNPlusOne {
        nPlusOne += 1
      }
      if let duration = request.duration, duration.isFinite, duration >= 0 {
        durations.append(duration)
      }
    }
    durations.sort()
    func percentile(_ fraction: Double) -> Int? {
      guard !durations.isEmpty else { return nil }
      let rank = Int(ceil(fraction * Double(durations.count)))
      return Int(exactly: (durations[rank - 1] * 1000).rounded())
    }
    median = percentile(0.5)
    p95 = percentile(0.95)
  }

  var errors: Int {
    failures + errorCodes.values.reduce(0, +)
  }

  var topErrors: String {
    errorCodes.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
      .prefix(5).map { "\($0.key) × \($0.value)" }.joined(separator: ", ")
  }

  var prompt: String {
    """
    Finished requests: \(count). Errors including network failures: \(errors). Network failures: \(failures).
    Most frequent HTTP error codes and counts: \(topErrors.isEmpty ? "none" : topErrors).
    Duplicate requests: \(duplicates). Requests in N+1 groups: \(nPlusOne).
    Median elapsed ms: \(median.map(String.init) ?? "unknown"). P95 elapsed ms: \(p95.map(String.init) ?? "unknown").
    """
  }

  enum Result {
    case empty
    case unavailable(SystemLanguageModel.Availability.UnavailableReason)
    case failed
    case generated(TrafficAdvice)
  }

  func analyze(
    korean: Bool,
    availability: SystemLanguageModel.Availability = SystemLanguageModel.default.availability,
    generate: (String, Bool) async throws -> TrafficAdvice = TrafficAnalysis.generate,
  ) async -> Result {
    guard count > 0 else { return .empty }
    if case let .unavailable(reason) = availability {
      return .unavailable(reason)
    }
    do {
      try Task.checkCancellation()
      let advice = try await generate(prompt, korean)
      guard
        !advice.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !advice.nextStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return .failed }
      return .generated(advice)
    } catch {
      return .failed
    }
  }

  private static func generate(_ facts: String, korean: Bool) async throws -> TrafficAdvice {
    let language = korean ? "polite Korean (해요체)" : "English"
    let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
      You assist a developer reviewing a single HTTP capture in Lens. Write both fields in \(language).
      Use only the supplied measurements. Focus on errors first, then repeated calls, then latency.
      Ask a single question a developer can answer by comparing the captured requests in Lens.
      Suggest one check of a specific response header, request path, status, or timing that would answer it.
      If 503 or 429 is observed, first check whether those responses include Retry-After and compare the delays if present.
      For 401 check WWW-Authenticate. Never ask for credentials or assume a header is present.
      If no errors or repeated calls were observed, focus on timing without implying there is a problem.
      Never infer a service outage or an incident from a status code. Do not claim to have seen individual requests.
      No assumed cause, prior baseline, invented paths, changes to data, links or Markdown.
      A missing duration is unknown. A count of zero means the issue was not observed.
      """)
    #if compiler(>=6.4)
    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 320)
    #else
    let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 320)
    #endif
    return try await session.respond(
      to: facts,
      generating: TrafficAdvice.self,
      options: options,
    ).content
  }
}

@Generable
nonisolated struct TrafficAdvice {
  @Guide(description: "One short diagnostic question about a measured pattern, ending with a question mark.")
  var question: String
  @Guide(description: "One brief, concrete next check using the request or response details.")
  var nextStep: String
}
