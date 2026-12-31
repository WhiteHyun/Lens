import Foundation
import FoundationModels

@Generable
nonisolated enum ChatIntent: String, CaseIterable {
  case answer
  case pauseCapture
  case resumeCapture
  case armBreakpoints
  case disarmBreakpoints
  case mockOnce
}

@Generable
nonisolated struct TrafficChatReply {
  @Guide(
    description: "Use answer for analysis and questions. Only propose an action when the user's latest message explicitly requests it. mockOnce means create a one-use Map Local rule from the attached response."
  )
  var intent: ChatIntent

  @Guide(description: "A concise answer in the user's language based only on the measurements. Do not claim to execute actions.")
  var answer: String
}

enum TrafficChatModel {
  private enum Failure: Error { case unavailable }

  static func respond(_ prompt: String) async throws -> TrafficChatReply {
    guard case .available = SystemLanguageModel.default.availability else { throw Failure.unavailable }
    let measurements = prompt.components(separatedBy: "Current scope: ").last?.components(separatedBy: "\nUser:").first ?? ""
    let guidance =
      if measurements.contains("503 ×") || measurements.contains("429 ×") {
        "For these status codes the relevant header is Retry-After. If asked about headers, compare Retry-After when present."
      } else if measurements.contains("401 ×") {
        "For these authentication errors compare WWW-Authenticate if present. Do not ask for credentials."
      } else {
        "Do not assume any headers were received."
      }
    let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
      You are the on-device HTTP debugging assistant in Lens. Respond to the last question in its language.
      In Korean, use polite Korean. Use history to resolve follow-up questions. Current facts supersede old ones.
      You have only aggregate counts, HTTP status codes and timing, never URLs, credentials, headers or bodies.
      You cannot see or search individual requests. Never say you found, checked or are looking for one, and never
      state a count that is not in the current facts, even when the user mentions it.
      Give one concrete next step. For a header question, name the header first and say what to compare.
      \(guidance)
      Do not infer outages, causes or trends without evidence. Missing timings are unknown. Use plain text.
      An action is a proposal requiring confirmation. Choose answer for general questions, explanations,
      hypotheticals, negations and unsupported tasks. Never repeat an action from history.
      """)
    #if compiler(>=6.4)
    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 420)
    #else
    let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 420)
    #endif
    return try await session.respond(to: prompt, generating: TrafficChatReply.self, options: options).content
  }
}
