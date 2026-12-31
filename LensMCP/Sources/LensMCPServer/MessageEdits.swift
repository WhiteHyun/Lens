import Foundation
import ProxyEngine

struct MessageEdits {
  var setHeaders: [(String, String)]?
  var removeHeaders: [String]?
  var body: String?

  init(_ arguments: ToolArguments) throws(ToolFailure) {
    setHeaders = try arguments.headers("set_headers")
    if let names = try arguments.array("remove_headers") {
      removeHeaders = try names.map { value throws(ToolFailure) in
        guard let name = value.stringValue, !name.isEmpty else {
          throw ToolFailure(message: "`remove_headers` must be a list of header names.")
        }
        return name
      }
    }
    body = try arguments.string("body")
  }

  var isEmpty: Bool {
    setHeaders == nil && removeHeaders == nil && body == nil
  }

  func apply(
    headers original: [(String, String)],
    body originalBody: Data?,
    keepsCharset: Bool = true,
  ) -> (headers: [(String, String)], body: Data?, removedContentEncoding: Bool) {
    var headers = original
    for name in removeHeaders ?? [] {
      headers.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
    }
    for (name, value) in setHeaders ?? [] {
      if let index = headers.firstIndex(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame }) {
        headers[index] = (name, value)
        let duplicates = headers.indices.dropFirst(index + 1).filter {
          headers[$0].0.caseInsensitiveCompare(name) == .orderedSame
        }
        for duplicate in duplicates.reversed() {
          headers.remove(at: duplicate)
        }
      } else {
        headers.append((name, value))
      }
    }

    guard let body else { return (headers, originalBody, false) }
    let namesSet = Set((setHeaders ?? []).map { $0.0.lowercased() })
    let sent = EditedBodyText.message(body, headers: headers, keepsCharset: keepsCharset) {
      namesSet.contains(headers[$0].0.lowercased())
    }
    let encodings = [headers, sent.headers].map { headers in
      headers.count { $0.0.caseInsensitiveCompare("Content-Encoding") == .orderedSame }
    }
    return (sent.headers, sent.body, encodings[0] != encodings[1])
  }
}

struct RequestLineEdits {
  var method: String?
  var url: String?

  init(_ arguments: ToolArguments) throws(ToolFailure) {
    method = try arguments.string("method").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
    url = try arguments.string("url")
  }

  var isEmpty: Bool {
    method == nil && url == nil
  }

  func apply(method original: String, url originalURL: String) throws(ToolFailure) -> (method: String, url: String) {
    var result = (method: original, url: originalURL)
    if let method {
      guard !method.isEmpty else { throw ToolFailure(message: "`method` can't be empty.") }
      result.method = method
    }
    if let url {
      guard let parsed = URL(string: url), parsed.host != nil, ["http", "https"].contains(parsed.scheme?.lowercased())
      else {
        throw ToolFailure(message: "`url` must be an absolute http or https URL, e.g. https://api.example.com/v1/items.")
      }
      result.url = url
    }
    return result
  }
}
