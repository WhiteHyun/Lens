import Foundation
import Synchronization

public nonisolated func catalogText(_ resource: LocalizedStringResource, in locale: Locale) -> String {
  var resource = resource
  resource.locale = locale
  return catalogText(resource)
}

// Foundation: outside English, `String(localized:)` with a resource reads the whole string table every time.
public nonisolated func catalogText(_ resource: LocalizedStringResource) -> String {
  CatalogTextCache.shared.text(for: resource)
}

final nonisolated class CatalogTextCache: Sendable {
  static let shared: CatalogTextCache = .init()

  let entriesPerBucket: Int
  let bucketLimit: Int

  private struct Entry: Sendable {
    let resource: LocalizedStringResource
    let text: String
  }

  private let buckets: Mutex<[String: [Entry]]> = .init([:])

  init(entriesPerBucket: Int = 16, bucketLimit: Int = 4096) {
    self.entriesPerBucket = entriesPerBucket
    self.bucketLimit = bucketLimit
  }

  func text(for resource: LocalizedStringResource) -> String {
    let key = Self.bucketKey(resource)
    if let text = buckets.withLock({ $0[key]?.first { $0.resource == resource }?.text }) {
      return text
    }
    // swiftlint:disable:next no_string_localized_resource
    let text = String(localized: resource)
    buckets.withLock { buckets in
      if buckets.count >= bucketLimit, buckets[key] == nil {
        buckets.removeAll(keepingCapacity: true)
      }
      var entries = buckets[key, default: []]
      guard !entries.contains(where: { $0.resource == resource }) else { return }
      if entries.count >= entriesPerBucket {
        entries.removeFirst()
      }
      entries.append(Entry(resource: resource, text: text))
      buckets[key] = entries
    }
    return text
  }

  var count: Int {
    buckets.withLock { $0.values.reduce(0) { $0 + $1.count } }
  }

  private static func bucketKey(_ resource: LocalizedStringResource) -> String {
    "\(resource.table ?? "")\u{1F}\(resource.locale.identifier)\u{1F}\(resource.key)"
  }
}

public nonisolated protocol CatalogError: LocalizedError {
  func description(in locale: Locale) -> String
}

extension CatalogError {
  public nonisolated var errorDescription: String? {
    description(in: .current)
  }
}

public nonisolated func englishDescription(of error: any Error) -> String {
  (error as? any CatalogError)?.description(in: Locale(identifier: "en")) ?? error.localizedDescription
}
