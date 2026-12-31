import Foundation

public enum CurlCommandBuilder {
  public static func command(method: String, url: String, headers: [(String, String)], body: Data?) -> String {
    var parts = ["curl -X '\(shellEscape(method))' '\(shellEscape(url))'"]
    var usesCompressedResponse = false

    for (key, value) in headers {
      if shouldUseCompressedResponse(forHeaderNamed: key, value: value) {
        usesCompressedResponse = true
        continue
      }
      parts.append("  -H '\(shellEscape(key)): \(shellEscape(value))'")
    }

    if usesCompressedResponse {
      parts.append("  --compressed")
    }

    if let body, !body.isEmpty {
      if let text = String(data: body, encoding: .utf8) {
        parts.append("  --data '\(shellEscape(text))'")
      } else {
        parts.append("  --data-binary @- # (binary body, \(body.count) bytes)")
      }
    }

    return parts.joined(separator: " \\\n")
  }

  public static func shouldUseCompressedResponse(forHeaderNamed name: String, value: String) -> Bool {
    guard name.lowercased() == "accept-encoding" else { return false }

    let encodings = value
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    return encodings.contains { !$0.isEmpty && $0 != "identity" }
  }

  public static func shellEscape(_ value: String) -> String {
    value.replacingOccurrences(of: "'", with: "'\\''")
  }
}
