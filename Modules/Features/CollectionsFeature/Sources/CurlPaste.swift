import Foundation
import LensFoundation

nonisolated enum CurlPaste {
  struct NoCommand: Error, Equatable, LocalizedError {
    var errorDescription: String? {
      String(localized: "The clipboard has no curl command")
    }
  }

  static func request(from text: String?) throws -> CurlCommandParser.Request {
    guard let text, CurlCommandParser.looksLikeCurl(text) else { throw NoCommand() }
    return try CurlCommandParser.parse(text)
  }
}
