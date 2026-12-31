import Foundation

@MainActor
public struct NPlusOneDetector {
  public static let gap: TimeInterval = 1
  public static let minimumCount = 5

  public struct Mark: Equatable, Sendable {
    public let group: UUID
    public let ids: [UUID]
  }

  private struct Kind: Hashable {
    let method: String
    let host: String
    let pattern: String
    let client: TrafficClientID
    let clientApp: TrafficClientApp.ID?
  }

  private struct Run {
    var ids: [UUID]
    var urls: Set<String>
    var last: Date
    var isMarked = false
  }

  private var runs: [Kind: Run] = [:]
  private var sincePrune = 0

  public init() {
  }

  public mutating func mark(for transaction: HttpTransaction) -> Mark? {
    guard
      !transaction.isSentByLens,
      !["CONNECT", "OPTIONS"].contains(transaction.method.uppercased()),
      !Self.isAsset(transaction)
    else { return nil }
    let kind = Kind(
      method: transaction.method.uppercased(),
      host: transaction.host.lowercased(),
      pattern: Self.pattern(of: transaction.url),
      client: transaction.clientID,
      clientApp: transaction.clientApp?.id,
    )
    let start = transaction.startTime
    let url = CacheBuster.url(of: transaction.url, at: start)
    defer {
      sincePrune += 1
      if sincePrune >= Self.pruneInterval {
        sincePrune = 0
        prune(before: start)
      }
    }
    guard var run = runs[kind], start.timeIntervalSince(run.last) <= Self.gap else {
      runs[kind] = Run(ids: [transaction.id], urls: [url], last: start)
      return nil
    }
    run.ids.append(transaction.id)
    run.urls.insert(url)
    run.last = max(run.last, start)
    defer { runs[kind] = run }
    if run.isMarked {
      return Mark(group: run.ids[0], ids: [transaction.id])
    }
    guard run.urls.count >= Self.minimumCount else { return nil }
    run.isMarked = true
    return Mark(group: run.ids[0], ids: run.ids)
  }

  public mutating func removeAll() {
    runs.removeAll()
  }

  public mutating func forget(_ removed: Set<UUID>) {
    runs = runs.filter { _, run in !run.ids.allSatisfy(removed.contains) }
  }

  private static let pruneInterval = 64

  mutating func prune(before now: Date) {
    runs = runs.filter { now.timeIntervalSince($0.value.last) <= Self.gap }
  }

  public nonisolated static func pattern(of url: URL) -> String {
    let parts = url.path(percentEncoded: true).split(separator: "/", omittingEmptySubsequences: false)
    let path = parts.map { isID($0) ? "{id}" : String($0) }.joined(separator: "/")
    let names = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
      .map(\.name)
      .filter { !CacheBuster.names.contains($0.lowercased()) }
    let query = Set(names).sorted()
    return query.isEmpty ? path : path + "?" + query.joined(separator: "&")
  }

  public nonisolated static func isID(_ part: Substring) -> Bool {
    guard !part.isEmpty else { return false }
    if part.allSatisfy(\.isNumber) {
      return true
    }
    if UUID(uuidString: String(part)) != nil {
      return true
    }
    let isToken = part.count >= 16 && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    return isToken && part.contains(where: \.isNumber)
  }

  private static let assetExtensions: Set<String> = [
    "avif",
    "bmp",
    "css",
    "gif",
    "heic",
    "ico",
    "jpeg",
    "jpg",
    "js",
    "m4a",
    "mjs",
    "mov",
    "mp3",
    "mp4",
    "otf",
    "png",
    "svg",
    "ttf",
    "wasm",
    "wav",
    "webm",
    "webp",
    "woff",
    "woff2",
  ]

  static func isAsset(_ transaction: HttpTransaction) -> Bool {
    if assetExtensions.contains(transaction.url.pathExtension.lowercased()) {
      return true
    }
    let accept = transaction.requestHeaders.first { $0.0.caseInsensitiveCompare("Accept") == .orderedSame }?.1
      .lowercased() ?? ""
    return ["image/", "font/", "video/", "audio/", "text/css"].contains { accept.hasPrefix($0) }
  }
}
