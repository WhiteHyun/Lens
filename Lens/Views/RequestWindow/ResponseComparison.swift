import ButtonsUI
import ComposableArchitecture
import DesignTokens
import Foundation
import ProxyEngine
import RequestWindowFeature
import SwiftUI
import TrafficFeature

struct ResponseComparison: View {
  let baseline: HttpTransaction
  let latest: HttpTransaction
  let store: StoreOf<RequestTab>
  @Environment(AppState.self) private var appState
  @State private var changes: [ResponseDifference]?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !store.history.ignoredPaths.isEmpty {
        restoreMenu
      }
      HStack(spacing: AppLayout.Padding.md) {
        caption(baseline)
        caption(latest)
      }
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.top, AppLayout.Padding.sm)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
          if let changes {
            let groups = ResponseDifference.Groups(changes, ignoring: store.history.ignoredPaths)
            if groups.unavailable {
              Text("Some captured bodies are unavailable.").foregroundStyle(.secondary)
            }
            if changes.isEmpty {
              Text("No differences found").foregroundStyle(.secondary)
            } else if groups.allHidden {
              Text("All changes are hidden.").foregroundStyle(.secondary)
            }
            DifferenceSections(groups: groups) { store.send(.history(.ignore($0))) }
          } else {
            ProgressView().controlSize(.small)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppLayout.Padding.md)
        .textSelection(.enabled)
      }
    }
    .task(id: [baseline.id, latest.id]) {
      changes = nil
      let result = await ResponseDifference.load(baseline, latest, appState: appState)
      if !Task.isCancelled {
        changes = result
      }
    }
  }

  private var restoreMenu: some View {
    Menu {
      Button("Show All Fields") { store.send(.history(.restoreAll)) }
        .accessibilityIdentifier("requestRestoreAll")
      Divider()
      ForEach(ResponseDifference.inOrder(store.history.ignoredPaths), id: \.self) { path in
        Button { store.send(.history(.restore(path))) } label: {
          Label(Self.title(of: path), systemImage: "eye")
        }
      }
    } label: {
      Label("Ignored Fields (\(store.history.ignoredPaths.count))", systemImage: "eye.slash")
    }
    .menuStyle(.button).buttonStyle(.lensQuiet)
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.top, AppLayout.Padding.sm)
    .accessibilityIdentifier("requestIgnoredFields")
  }

  private static func title(of path: String) -> String {
    let message = path.hasPrefix("Response.") ? String(localized: "Response") : String(localized: "Request")
    return "\(message) · \(ResponseDifference.name(of: path))"
  }

  private func caption(_ row: HttpTransaction) -> some View {
    let number = store.history.entries.first { $0.id == row.id }?.number
    return Text(verbatim: Self.caption(number, row))
      .font(.appMonoSmall)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  static func caption(_ number: Int?, _ row: HttpTransaction) -> String {
    let status = row.statusCode.map(String.init) ?? TrafficTransactionRow.durationLabel(row)
    let parts = [number.map { "#\($0)" }, status].compactMap(\.self) + TrafficTransactionRow.measures(row)
    return parts.joined(separator: " · ")
  }
}

struct TrafficPeekComparison: View {
  let baseline: HttpTransaction
  let latest: HttpTransaction

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: AppLayout.Padding.md) {
        heading(baseline)
        heading(latest)
      }
      .padding(AppLayout.Padding.md)
      Divider()
      TrafficDifferences(baseline: baseline, latest: latest)
    }
  }

  private func heading(_ row: HttpTransaction) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: AppLayout.Padding.sm) {
        Text(verbatim: row.method).font(.appMonoSmall)
        Text(verbatim: row.url.path).lineLimit(1).truncationMode(.middle)
          .font(.appHeadline)
        if let code = row.statusCode {
          Text(String(code)).font(.appMonoSmall).foregroundStyle(Color.forStatusCode(code))
        }
      }
      Text(verbatim: measures(row))
        .font(.appMonoSmall)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func measures(_ row: HttpTransaction) -> String {
    (["#\(row.sequenceNumber)"] + TrafficTransactionRow.measures(row)).joined(separator: " · ")
  }
}

nonisolated struct ResponseDifference: Sendable, Equatable {
  @MainActor
  static func load(_ baseline: HttpTransaction, _ latest: HttpTransaction, appState: AppState) async -> [Self] {
    for row in [baseline, latest] {
      guard !Task.isCancelled else { return [] }
      await appState.loadBodies(of: row)
    }
    let old = Snapshot(baseline)
    let new = Snapshot(latest)
    return await Task.detached(priority: .userInitiated) { compare(old, new) }.value
  }

  let path: String
  let old: String?
  let new: String?
  var isMasked = false

  var name: String {
    Self.name(of: path)
  }

  var canIgnore: Bool {
    path.hasPrefix("Params[") || ["Request.", "Response."].contains {
      path.hasPrefix($0 + "headers.") || path.hasPrefix($0 + "body.") || path.hasPrefix($0 + "body[")
    }
  }

  struct Groups {
    var requests: [ResponseDifference] = []
    var responses: [ResponseDifference] = []
    var unavailable = false
    var allHidden: Bool {
      !unavailable && requests.isEmpty && responses.isEmpty
    }

    init(_ changes: [ResponseDifference], ignoring paths: Set<String>) {
      for change in changes {
        if change.old == nil, change.new == nil {
          unavailable = true
        } else if paths.contains(change.path), change.canIgnore {
          continue
        } else if change.path.hasPrefix("Response.") {
          responses.append(change)
        } else {
          requests.append(change)
        }
      }
    }
  }

  struct Snapshot: Sendable {
    var fields: [String: String] = [:]
    var request: Data?
    var response: Data?
    let requestMissing: Bool
    let responseMissing: Bool

    init(_ row: HttpTransaction) {
      fields["Request.method"] = row.method
      let parts = URLComponents(url: row.url, resolvingAgainstBaseURL: false)
      fields["Request.host"] = parts?.host
      fields["Request.scheme"] = parts?.scheme
      fields["Request.port"] = parts?.port.map(String.init)
      fields["Request.path"] = parts?.percentEncodedPath
      fields["Response.status"] = row.statusCode.map(String.init)
      for (index, item) in (parts?.queryItems ?? []).enumerated() {
        fields["Params[\(index)]." + item.name] = item.value ?? "(flag)"
      }
      for (type, headers) in [("Request", row.requestHeaders), ("Response", row.responseHeaders ?? [])] {
        for (key, value) in headers {
          let name = type + ".headers." + key.lowercased()
          fields[name] = fields[name].map { $0 + ", " + value } ?? value
        }
      }
      request = row.requestBody
      response = row.responseBody
      requestMissing = row.hasRequestBody && request == nil
      responseMissing = row.hasResponseBody && response == nil
    }

    func text(of body: Data?, in message: String) -> Data? {
      HTTPBodyDecoder.searchableData(
        bodyData: body,
        contentTypeHeader: fields[message + ".headers.content-type"],
        contentEncodingHeader: fields[message + ".headers.content-encoding"],
      ) ?? body
    }
  }

  static func compare(_ a: Snapshot, _ b: Snapshot) -> [Self] {
    var result = differences(a.fields, b.fields)
    let missingRequest = a.requestMissing || b.requestMissing
    let missingResponse = a.responseMissing || b.responseMissing
    if !missingRequest {
      result += body("Request.body", a.text(of: a.request, in: "Request"), b.text(of: b.request, in: "Request"))
    }
    if !missingResponse {
      result += body("Response.body", a.text(of: a.response, in: "Response"), b.text(of: b.response, in: "Response"))
    }
    if missingRequest || missingResponse {
      result.append(Self(path: String(localized: "Some captured bodies are unavailable."), old: nil, new: nil))
    }
    return result.sorted { place($0.path) < place($1.path) }
  }

  private static func differences(_ a: [String: String], _ b: [String: String]) -> [Self] {
    inOrder(Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }).map { key in
      let sensitive = isMaskedHeader(key)
        || ["password", "token", "secret", "authorization", "cookie", "api-key", "apikey", "api_key"]
        .contains { key.localizedCaseInsensitiveContains($0) }
      if sensitive {
        return Self(path: key, old: a[key].map { _ in "••••" }, new: b[key].map { _ in "••••" }, isMasked: true)
      }
      let shown = cut(a[key], b[key])
      return Self(path: key, old: shown.old, new: shown.new)
    }
  }

  private static func isMaskedHeader(_ path: String) -> Bool {
    ["Request.headers.", "Response.headers."].contains { message in
      path.hasPrefix(message) && SensitiveHeaderClassifier.isSensitive(headerName: String(path.dropFirst(message.count)))
    }
  }

  static func body(_ label: String, _ old: Data?, _ new: Data?) -> [Self] {
    guard old != new else { return [] }
    func fields(_ data: Data?) -> [String: String]? {
      guard let data else { return [:] }
      let numbers = JSONNumberSpelling()
      guard
        data.count <= 1_048_576,
        let root = try? JSONSerialization.jsonObject(with: numbers.protecting(data), options: [.fragmentsAllowed])
      else { return nil }
      var output = [String: String]()
      var nodes = 0
      func walk(_ value: Any, path: String, depth: Int) -> Bool {
        nodes += 1
        guard nodes < 5000, depth < 48, path.utf8.count <= 2048 else { return false }
        if let object = value as? [String: Any] {
          if object.isEmpty {
            output[path] = "{}"
          }
          for (key, child) in object {
            let escaped = key.replacingOccurrences(of: "\\", with: "\\\\")
              .replacingOccurrences(of: ".", with: "\\.").replacingOccurrences(of: "[", with: "\\[")
            guard walk(child, path: path + "." + escaped, depth: depth + 1) else { return false }
          }
        } else if let array = value as? [Any] {
          if array.isEmpty {
            output[path] = "[]"
          }
          for (i, child) in array.enumerated() {
            guard walk(child, path: "\(path)[\(i)]", depth: depth + 1) else { return false }
          }
        } else if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) {
          output[path] = String(decoding: numbers.restoring(bytes), as: UTF8.self)
        }
        return true
      }
      return walk(root, path: label, depth: 0) ? output : nil
    }
    if let a = fields(old), let b = fields(new) {
      return differences(a, b)
    }
    func size(_ data: Data) -> String {
      String(localized: "\(data.count) bytes")
    }
    return [Self(path: label + " · " + String(localized: "Body changed"), old: old.map(size), new: new.map(size))]
  }
}

nonisolated extension ResponseDifference {
  static func name(of path: String) -> String {
    if path.hasPrefix("Params["), let end = path.firstIndex(of: "]") {
      return title(String(localized: "Query"), path[end...].dropFirst("].".count))
    }
    guard let message = ["Request.", "Response."].first(where: { path.hasPrefix($0) }) else { return path }
    let field = path.dropFirst(message.count)
    switch field {
    case "method": return String(localized: "Method")
    case "scheme": return String(localized: "Scheme")
    case "host": return String(localized: "Host")
    case "port": return String(localized: "Port")
    case "path": return String(localized: "Path")
    case "status": return String(localized: "Status")
    default: break
    }
    if field.hasPrefix("headers.") {
      return title(String(localized: "Headers"), field.dropFirst("headers.".count))
    }
    if field.hasPrefix("body · ") {
      return String(localized: "Body changed")
    }
    let value = field.dropFirst("body".count)
    return title(String(localized: "Body"), value.hasPrefix(".") ? value.dropFirst() : value)
  }

  private static func title(_ part: String, _ field: Substring) -> String {
    field.isEmpty ? part : "\(part) · \(field)"
  }

  static func inOrder(_ paths: Set<String>) -> [String] {
    paths
      .sorted { one, other in
        let order = one.compare(other, options: .numeric)
        return order == .orderedSame ? one < other : order == .orderedAscending
      }
      .sorted { place($0) < place($1) }
  }

  private static func place(_ path: String) -> Int {
    places.firstIndex { path.hasPrefix($0) } ?? places.count
  }

  private static let places = [
    "Request.method",
    "Request.scheme",
    "Request.host",
    "Request.port",
    "Request.path",
    "Params[",
    "Request.body",
    "Request.headers.",
    "Response.status",
    "Response.body",
    "Response.headers.",
  ]
}

nonisolated extension ResponseDifference {
  private static let limit = 512
  private static let context = 40

  static func changedPart(of value: String, against other: String) -> Range<String.Index>? {
    guard value.count > context, other.count > context else { return nil }
    let same = commonEnds(value, other)
    let start = value.index(value.startIndex, offsetBy: same.start)
    return start ..< value.index(value.endIndex, offsetBy: -same.end)
  }

  private static func cut(_ old: String?, _ new: String?) -> (old: String?, new: String?) {
    let longest = max(old?.count ?? 0, new?.count ?? 0)
    guard longest > limit else { return (old, new) }
    let same = commonEnds(old ?? "", new ?? "")
    let start = max(0, same.start - context)
    let excess = max(0, longest - start - limit)
    func shown(_ value: String) -> String {
      let end = excess <= same.end ? value.count - excess : min(value.count, start + limit)
      let part = value.dropFirst(start).prefix(end - start)
      return "\(start > 0 ? "…" : "")\(part)\(end < value.count ? "…" : "")"
    }
    return (old.map(shown), new.map(shown))
  }

  private static func commonEnds(_ one: String, _ other: String) -> (start: Int, end: Int) {
    var start = 0
    for (a, b) in zip(one, other) {
      guard a == b else { break }
      start += 1
    }
    let rest = min(one.count, other.count) - start
    var end = 0
    for (a, b) in zip(one.reversed(), other.reversed()).prefix(rest) {
      guard a == b else { break }
      end += 1
    }
    return (start, end)
  }
}
