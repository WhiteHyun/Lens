import Foundation
import LensFoundation
import ProxyEngine

nonisolated struct PostmanRequest {
  typealias Object = [String: Any]
  let url: String
  var headers: [OrderedRequestHeader]
  var body: Data?
  var unchecked: UncheckedRows = .init()

  init?(_ value: Any?) {
    let object = value as? Object ?? [:]
    guard let address = Self.address(object["url"] ?? value), !address.text.isEmpty else { return nil }
    url = address.text
    unchecked.parameters = address.unchecked
    let rows = Self.requestHeaders(object["header"])
    headers = rows.on
    unchecked.headers = rows.off.map { UncheckedRows.Header(position: $0, name: $1.name, value: $1.value) }
    guard let payload = object["body"] as? Object, payload["disabled"] as? Bool != true else { return }
    let mode = payload["mode"] as? String ?? "raw"
    switch mode {
    case "none": break

    case "raw":
      body = (payload["raw"] as? String).map { Data($0.utf8) }
      let options = payload["options"] as? Object
      let language = (options?["raw"] as? Object)?["language"] as? String
      if
        let language, let type = [
          "json": "application/json",
          "xml": "application/xml",
          "html": "text/html",
          "text": "text/plain",
          "javascript": "application/javascript",
        ][language] {
        contentType(type)
      }

    case "urlencoded":
      guard let rows = payload[mode] as? [Object] else { return nil }
      let pairs = Self.split(rows) { row -> String? in
        guard let key = row["key"] as? String else { return nil }
        return RequestFieldEncoding.form.template(key) + "=" + RequestFieldEncoding.form.template(row["value"] as? String ?? "")
      }
      body = Data(pairs.on.joined(separator: "&").utf8)
      unchecked.fields = pairs.off.map { UncheckedRows.Pair(position: $0, text: $1) }
      contentType("application/x-www-form-urlencoded")

    case "formdata":
      guard let rows = payload[mode] as? [Object], multipart(Self.enabled(rows)) else { return nil }

    case "graphql":
      guard let graph = payload[mode] as? Object, let query = graph["query"] as? String else { return nil }
      let numbers = JSONNumberSpelling()
      var json: Object = ["query": query]
      if let text = graph["variables"] as? String {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          guard
            let variables = try? JSONSerialization.jsonObject(with: numbers.protecting(Data(text.utf8))) as? Object
          else { return nil }
          json["variables"] = variables
        }
      } else if let variables = graph["variables"] as? Object {
        json["variables"] = variables
      } else if let value = graph["variables"], !(value is NSNull) {
        return nil
      }
      if let name = graph["operationName"] as? String {
        json["operationName"] = name
      }
      body = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]))
        .map(numbers.restoring)
      contentType("application/json")

    default: return nil
    }
  }

  private static func isEnabled(_ row: Object) -> Bool {
    row["disabled"] as? Bool != true && row["enabled"] as? Bool != false
  }

  private static func enabled(_ rows: Any?) -> [Object] {
    (rows as? [Object] ?? []).filter(isEnabled)
  }

  private static func split<Row>(
    _ list: Any?,
    _ read: (Object) -> Row?,
  ) -> (on: [Row], off: [(position: Int, row: Row)]) {
    var on = [Row]()
    var off = [(position: Int, row: Row)]()
    for object in list as? [Object] ?? [] {
      guard let row = read(object) else { continue }
      if isEnabled(object) {
        on.append(row)
      } else if ["key", "value"].contains(where: { (object[$0] as? String)?.isEmpty == false }) {
        off.append((on.count + off.count, row))
      }
    }
    return (on, off)
  }

  private static func requestHeaders(
    _ value: Any?
  ) -> (on: [OrderedRequestHeader], off: [(position: Int, row: OrderedRequestHeader)]) {
    if let text = value as? String {
      let lines = text.split(whereSeparator: \.isNewline).compactMap { line -> OrderedRequestHeader? in
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return .init(name: name, value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
      }
      return (lines, [])
    }
    return split(value) { row -> OrderedRequestHeader? in
      guard
        let name = row["key"] as? String, let value = row["value"] as? String,
        !name.contains(where: \.isNewline), !value.contains(where: \.isNewline)
      else { return nil }
      return .init(name: name, value: value)
    }
  }

  private mutating func contentType(_ value: String) {
    guard !headers.contains(where: { $0.name.lowercased() == "content-type" }) else { return }
    headers.append(.init(name: "Content-Type", value: value))
  }

  private mutating func multipart(_ rows: [Object]) -> Bool {
    let boundary = "Lens-" + UUID().uuidString
    var text = ""
    for row in rows {
      guard
        (row["type"] as? String ?? "text") == "text", row["src"] == nil || row["src"] is NSNull,
        let key = row["key"] as? String, !key.contains(where: \.isNewline),
        let value = row["value"] as? String
      else { return false }
      let name = key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      text += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n"
      if let type = row["contentType"] as? String, !type.isEmpty {
        guard !type.contains(where: \.isNewline) else { return false }
        text += "Content-Type: \(type)\r\n"
      }
      text += "\r\n\(value)\r\n"
    }
    let type = "multipart/form-data; boundary=" + boundary
    if let index = headers.firstIndex(where: { $0.name.lowercased() == "content-type" }) {
      guard headers[index].value.lowercased().split(separator: ";").first == "multipart/form-data" else { return false }
      headers[index] = .init(name: headers[index].name, value: type)
    } else {
      contentType(type)
    }
    body = Data((text + "--\(boundary)--\r\n").utf8)
    return true
  }

  private static func address(_ value: Any?) -> (text: String, unchecked: [UncheckedRows.Pair])? {
    let object = value as? Object ?? [:]
    var address = value as? String ?? object["raw"] as? String ?? ""
    if address.isEmpty {
      let host = object["host"] as? String ?? (object["host"] as? [String])?.joined(separator: ".")
      guard let host, !host.isEmpty else { return nil }
      let scheme = object["protocol"] as? String
      address = (scheme.map { $0 + "://" } ?? (host.hasPrefix("{{") ? "" : "https://")) + host
      if let port = object["port"] as? String, !port.isEmpty {
        address += ":" + port
      }
      let path = object["path"] as? String ?? (object["path"] as? [String])?.joined(separator: "/") ?? ""
      if !path.isEmpty {
        address += path.hasPrefix("/") ? path : "/" + path
      }
      if let hash = object["hash"] as? String {
        address += "#" + hash
      }
    }
    let hash = address.firstIndex(of: "#") ?? address.endIndex
    let fragment = String(address[hash...])
    let base = address[..<hash]
    let question = base.firstIndex(of: "?") ?? hash
    var variables = [String: String]()
    for row in enabled(object["variable"]) {
      if let key = row["key"] as? String, let value = row["value"] as? String, !value.isEmpty {
        variables[key] = RequestFieldEncoding.query.template(value, preservingEscapes: true)
      }
    }
    var path = ""
    for (index, part) in base[..<question].split(separator: "/", omittingEmptySubsequences: false).enumerated() {
      if index > 0 {
        path += "/"
      }
      if part.first == ":", RequestVariables.isValidName(String(part.dropFirst())) {
        let key = String(part.dropFirst())
        path += variables[key] ?? "{{" + key + "}}"
      } else {
        path += part
      }
      guard path.utf8.count <= 10_000_000 else { return nil }
    }
    if let rows = object["query"] as? [Object], question == hash || enabled(rows).count != rows.count {
      let query = split(rows) { row -> String? in
        guard let key = row["key"] as? String else { return nil }
        let name = RequestFieldEncoding.query.template(key, preservingEscapes: true)
        guard let value = row["value"] as? String else { return name }
        return name + "=" + RequestFieldEncoding.query.template(value, preservingEscapes: true)
      }
      let text = path + (query.on.isEmpty ? "" : "?" + query.on.joined(separator: "&")) + fragment
      return (text, query.off.map { UncheckedRows.Pair(position: $0, text: $1) })
    }
    return (path + base[question...] + fragment, [])
  }
}
