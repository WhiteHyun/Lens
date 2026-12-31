import DesignTokens
import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI
import TooltipUI
import TransactionDetailUI

nonisolated struct TrafficField: Identifiable, Equatable, Sendable {
  let id: UUID = .init()
  let method: String
  let origin: String
  let path: String
  let location: JSONLocation

  init(row: HttpTransaction, location: JSONLocation) {
    method = row.method
    origin = Self.origin(of: row)
    path = row.url.path(percentEncoded: true)
    self.location = location
  }

  private static func origin(of row: HttpTransaction) -> String {
    let host = row.url.host(percentEncoded: true) ?? row.host
    let scheme = row.url.scheme ?? (row.isHTTPS ? "https" : "http")
    let port = row.url.port.map { ":\($0)" } ?? ""
    return "\(scheme.lowercased())://\(host.lowercased())\(port)"
  }

  func matches(_ row: HttpTransaction) -> Bool {
    row.method == method && row.url.path(percentEncoded: true) == path && Self.origin(of: row) == origin
  }

  var label: String {
    location.expression ?? location.lastKey ?? "$"
  }

  var title: String {
    "\(method) \(origin)\(path) · \(label)"
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.method == rhs.method && lhs.origin == rhs.origin && lhs.path == rhs.path && lhs.location == rhs.location
  }
}

nonisolated struct TrafficJSON: Sendable {
  let body: Data?
  let contentType: String?
  let encoding: String?
  static let limit = 2 * 1024 * 1024

  init(_ data: Data?, headers: [(String, String)]) {
    body = data
    contentType = HTTPBodyText.header("Content-Type", in: headers)
    encoding = HTTPBodyText.header("Content-Encoding", in: headers)
  }

  func decode() -> Any? {
    guard
      let body, body.count <= Self.limit,
      let bytes = HTTPBodyDecoder.searchableData(
        bodyData: body,
        contentTypeHeader: contentType,
        contentEncodingHeader: encoding,
        maxDecodedSize: Self.limit,
      ), bytes.count <= Self.limit
    else { return nil }
    return try? JSONSerialization.jsonObject(with: bytes, options: .fragmentsAllowed)
  }

  func readings(_ fields: [TrafficField]) -> [UUID: String] {
    guard let root = decode() else { return [:] }
    var values = [UUID: String]()
    for field in fields {
      var value: Any? = root
      for component in field.location.components {
        switch component {
        case let .key(key): value = (value as? [String: Any])?[key]
        case let .index(index):
          if let array = value as? [Any], array.indices.contains(index) {
            value = array[index]
          } else {
            value = nil
          }
        }
      }
      guard let value else { continue }
      switch value {
      case is NSNull: values[field.id] = "null"
      case let items as [Any]: values[field.id] = "[\(items.count)]"
      case let object as [String: Any]: values[field.id] = "{\(object.count)}"
      case let string as String:
        values[field.id] = string.isEmpty ? "\"\"" : String(string.prefix(160))
      case let number as NSNumber:
        values[field.id] = CFGetTypeID(number) == CFBooleanGetTypeID() ? String(number.boolValue) : number.stringValue
      default: break
      }
    }
    return values
  }
}

@MainActor
final class TrafficReadings {
  struct Key: Hashable {
    let row: UUID
    let completed: Date?
    let size: Int?
    let fields: [UUID]

    init(_ row: HttpTransaction, _ fields: [TrafficField]) {
      self.row = row.id
      completed = row.completionTime
      size = row.responseSize
      self.fields = fields.map(\.id)
    }
  }

  private var pending: [Key: Task<[UUID: String], Never>] = [:]
  private var cache: [Key: [UUID: String]] = [:]
  private var order: [Key] = []
  private var generation = 0

  func clear() {
    generation &+= 1
    for task in pending.values {
      task.cancel()
    }
    pending.removeAll()
    cache.removeAll()
    order.removeAll()
  }

  func forget(_ rows: Set<UUID>) {
    for (key, task) in pending where rows.contains(key.row) {
      task.cancel()
      pending[key] = nil
    }
    cache = cache.filter { !rows.contains($0.key.row) }
    order.removeAll { rows.contains($0.row) }
  }

  func fetch(row: HttpTransaction, fields: [TrafficField], loader: TrafficBodyLoader) async -> [UUID: String] {
    let matching = fields.filter { $0.matches(row) }
    guard !matching.isEmpty, row.completionTime != nil, (row.responseSize ?? 0) <= TrafficJSON.limit else { return [:] }
    let key = Key(row, matching)
    if let result = cache[key] {
      return result
    }
    if let task = pending[key] {
      return await task.value
    }
    let original = generation
    let task = Task {
      guard !Task.isCancelled, await loader.load(row), !Task.isCancelled else { return [UUID: String]() }
      let source = TrafficJSON(row.responseBody, headers: row.responseHeaders ?? [])
      return await Task.detached(priority: .utility) { source.readings(matching) }.value
    }
    pending[key] = task
    let values = await task.value
    guard generation == original, pending.removeValue(forKey: key) != nil else { return [:] }
    guard row.bodiesLoaded, key == Key(row, matching) else { return [:] }
    if order.count >= 256 {
      cache[order.removeFirst()] = nil
    }
    order.append(key)
    cache[key] = values
    return values
  }
}

struct TrafficReadingLabel: View {
  let tools: TrafficTools
  let field: TrafficField
  let row: HttpTransaction
  @Environment(\.trafficBodyLoader) private var loader
  @State private var result: (TrafficReadings.Key, String)?

  var body: some View {
    let fields = tools.fields
    let key = TrafficReadings.Key(row, fields)
    let text = result?.0 == key ? result?.1 ?? "—" : "…"
    Text(verbatim: text)
      .font(.appMonoSmall)
      .lineLimit(1)
      .task(id: key) {
        let values = await tools.readings.fetch(row: row, fields: fields, loader: loader)
        guard !Task.isCancelled else { return }
        result = (key, values[field.id] ?? "—")
      }
  }
}

struct TrafficWatchStrip: View {
  let tools: TrafficTools

  var body: some View {
    if !tools.watches.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: AppLayout.Padding.lg) {
          ForEach(tools.watches) { field in
            let pair = tools.recent[field.id] ?? []
            HStack(spacing: AppLayout.Padding.xs) {
              Image(systemName: "eye").foregroundStyle(.secondary)
              Text(verbatim: field.label).font(.appCaption.weight(.medium))
              if pair.count == 2 {
                TrafficReadingLabel(tools: tools, field: field, row: pair[1])
                  .foregroundStyle(.secondary).frame(maxWidth: 108)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
              }
              if let row = pair.first {
                TrafficReadingLabel(tools: tools, field: field, row: row)
                  .frame(maxWidth: 144).accessibilityIdentifier("trafficWatchValue")
              } else {
                Text(verbatim: "—")
              }
              Button("Remove Watch", systemImage: "xmark") { tools.remove(field, column: false) }
                .buttonStyle(.borderless).labelStyle(.iconOnly)
            }
            .lensTooltip(verbatim: field.title)
          }
        }
        .font(.appCaption)
        .padding(.horizontal, AppLayout.Padding.md)
        .frame(height: 32)
      }
      Divider()
    }
  }
}
