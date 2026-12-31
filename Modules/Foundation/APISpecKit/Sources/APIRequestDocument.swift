import Foundation

public struct APIRequestDocument: Sendable {
  public struct Parameter: Sendable {
    public let name: String
    public let value: String?
    public let isHeader: Bool
  }

  public struct Request: Sendable {
    public let title: String
    public let method: String
    public let server: APISpec.Server?
    public let path: String
    public let parameters: [Parameter]
    public let contentType: String?
    public let body: String?
  }

  public let title: String
  public let requests: [Request]
  public let skippedPaths: Int
  public let skippedFields: Int
}

extension APISpecReader {
  public static func readRequests(_ data: Data) throws(APISpecReadError) -> APIRequestDocument {
    let document = try SpecDocument.read(data)
    try validate(document)
    var refs = References(root: document)
    var requests = [APIRequestDocument.Request]()
    var skippedPaths = 0
    var skipped = 0
    var budget = SpecDocument.maximumBytes
    let rootServer = servers(document["servers"]).first
    for path in document["paths"]?.members ?? [] where path.key.hasPrefix("/") {
      guard let item = refs.resolve(path.value) else { skippedPaths += 1; continue }
      let pathServer = item["servers"].map { servers($0).first } ?? rootServer
      for member in item.members where methods.contains(member.key.lowercased()) && member.value.isObject {
        let operation = member.value
        let method = member.key.uppercased()
        let server = operation["servers"].map { servers($0).first } ?? pathServer
        let fields = requestParameters(item, operation, references: &refs, skipped: &skipped)
        let payload = requestBody(operation["requestBody"], references: &refs, skipped: &skipped)
        budget -= path.key.utf8.count + (server?.url.utf8.count ?? 0) + (payload.body?.utf8.count ?? 0)
        for field in fields {
          budget -= field.name.utf8.count + (field.value?.utf8.count ?? 0)
        }
        guard budget >= 0 else { throw .tooLarge }
        requests.append(.init(
          title: trimmed(operation["summary"]?.string) ?? trimmed(operation["operationId"]?.string) ?? "\(method) \(path.key)",
          method: method,
          server: server,
          path: path.key,
          parameters: fields,
          contentType: payload.type,
          body: payload.body,
        ))
      }
    }
    guard !requests.isEmpty else { throw .noOperations }
    return APIRequestDocument(
      title: trimmed(document["info"]?["title"]?.text) ?? "API",
      requests: requests,
      skippedPaths: skippedPaths,
      skippedFields: skipped,
    )
  }

  private static func requestParameters(
    _ item: SpecValue,
    _ operation: SpecValue,
    references: inout References,
    skipped: inout Int,
  ) -> [APIRequestDocument.Parameter] {
    var ordered = [SpecValue]()
    var indexes = [String: Int]()
    for row in (item["parameters"]?.items ?? []) + (operation["parameters"]?.items ?? []) {
      guard let field = references.resolve(row), let location = field["in"]?.string, let name = trimmed(field["name"]?.string)
      else { skipped += 1; continue }
      if location == "path" {
        continue
      }
      let header = location == "header"
      guard header || location == "query", !name.contains(where: \.isNewline) else { skipped += 1; continue }
      if header, ["authorization", "content-type", "accept"].contains(name.lowercased()) {
        continue
      }
      let key = location + ":" + (header ? name.lowercased() : name)
      if let index = indexes[key] {
        ordered[index] = field
      } else {
        indexes[key] = ordered.count
        ordered.append(field)
      }
    }
    var fields = [APIRequestDocument.Parameter]()
    for field in ordered {
      guard let name = trimmed(field["name"]?.string) else { continue }
      let value = example(field, references: &references)
      let header = field["in"]?.string == "header"
      if value == nil, field["required"] != .bool(true) {
        continue
      }
      if let value, value.text == nil || (header && value.text?.contains(where: \.isNewline) == true) {
        skipped += 1
        continue
      }
      fields.append(.init(name: name, value: value?.text, isHeader: header))
    }
    return fields
  }

  private static func example(_ item: SpecValue, references: inout References) -> SpecValue? {
    if let example = item["example"] {
      return example
    }
    for entry in item["examples"]?.members ?? [] {
      if let value = references.resolve(entry.value)?["value"] {
        return value
      }
    }
    guard let schema = item["schema"], let resolved = references.resolve(schema) else { return nil }
    return resolved["example"] ?? resolved["examples"]?.items.first ?? resolved["default"]
  }

  private static func requestBody(
    _ source: SpecValue?,
    references: inout References,
    skipped: inout Int,
  ) -> (type: String?, body: String?) {
    guard let source else { return (nil, nil) }
    guard
      let request = references.resolve(source),
      let (type, media) = preferredMedia(request["content"], references: &references),
      let type, !type.contains(where: \.isNewline),
      isJSON(type) || type.lowercased().hasPrefix("text/"),
      let value = example(media, references: &references)
    else {
      skipped += 1
      return (nil, nil)
    }
    return (type, body(value, contentType: type))
  }
}
