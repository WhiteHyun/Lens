import Foundation

public nonisolated enum RequestSafety {
  /// RFC 9110 9.2.1: the safe methods.
  private static let safeMethods: Set<String> = ["GET", "HEAD", "OPTIONS", "TRACE"]

  public static func canChangeData(method: String) -> Bool {
    !safeMethods.contains(method.trimmingCharacters(in: .whitespaces).uppercased())
  }

  public static func summary(method: String, url: URL) -> String {
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    components?.query = nil
    components?.fragment = nil
    components?.user = nil
    components?.password = nil
    return "\(method) \(components?.string ?? url.absoluteString)"
  }
}
