import Foundation

public enum TrafficScope: String, Sendable, Equatable, CaseIterable {
  case all
  case api
  case errors
  case slow

  public static let slowThreshold: TimeInterval = 1

  public func matches(_ transaction: HttpTransaction) -> Bool {
    switch self {
    case .all:
      return true

    case .api:
      return !transaction.isUninspectedTunnel && Self.isAPICall(transaction)

    case .errors:
      guard !transaction.isUninspectedTunnel else { return false }
      return transaction.connectionState == .failed || (transaction.statusCode ?? 0) >= 400

    case .slow:
      guard
        !transaction.isUninspectedTunnel,
        !transaction.isWebSocket,
        Self.mimeType(in: transaction.responseHeaders) != "text/event-stream",
        let duration = transaction.duration
      else { return false }
      return duration >= Self.slowThreshold
    }
  }

  static func isAPICall(_ transaction: HttpTransaction) -> Bool {
    if transaction.isWebSocket {
      return true
    }
    let pathExtension = transaction.url.pathExtension.lowercased()
    if pathExtension == "map" {
      return false
    }
    let mimeType = mimeType(in: transaction.responseHeaders)
    if let mimeType, isDataType(mimeType) {
      return true
    }
    if let destination = header("sec-fetch-dest", in: transaction.requestHeaders)?.lowercased() {
      return destination == "empty" || destination == "websocket"
    }
    let isSuccess = (transaction.statusCode ?? 0) < 300
    if isSuccess, let mimeType, isPageOrAssetType(mimeType) {
      return false
    }
    return !assetExtensions.contains(pathExtension)
  }

  private static func isDataType(_ mimeType: String) -> Bool {
    if isPageOrAssetType(mimeType) {
      return false
    }
    if mimeType.hasSuffix("+json") || mimeType.hasSuffix("+xml") || mimeType.hasPrefix("multipart/") {
      return true
    }
    if mimeType.hasPrefix("application/grpc") || mimeType.hasPrefix("application/graphql") {
      return true
    }
    return dataTypes.contains(mimeType)
  }

  private static func isPageOrAssetType(_ mimeType: String) -> Bool {
    if assetTypePrefixes.contains(where: mimeType.hasPrefix) {
      return true
    }
    return assetTypes.contains(mimeType)
  }

  private static let dataTypes: Set<String> = [
    "application/json",
    "application/xml",
    "text/xml",
    "application/x-www-form-urlencoded",
    "application/x-ndjson",
    "application/x-protobuf",
    "application/protobuf",
    "application/vnd.google.protobuf",
    "application/msgpack",
    "application/x-msgpack",
    "application/cbor",
    "text/event-stream",
  ]

  private static let assetTypePrefixes = ["image/", "font/", "audio/", "video/", "application/font-", "application/x-font-"]

  private static let assetTypes: Set<String> = [
    "text/html",
    "application/xhtml+xml",
    "text/css",
    "text/javascript",
    "application/javascript",
    "application/x-javascript",
    "text/ecmascript",
    "application/ecmascript",
    "application/wasm",
    "application/manifest+json",
    "application/vnd.ms-fontobject",
    "application/vnd.apple.mpegurl",
    "application/x-mpegurl",
    "application/dash+xml",
  ]

  private static let assetExtensions: Set<String> = [
    "html",
    "htm",
    "css",
    "js",
    "mjs",
    "map",
    "wasm",
    "png",
    "jpg",
    "jpeg",
    "gif",
    "webp",
    "avif",
    "svg",
    "ico",
    "bmp",
    "heic",
    "woff",
    "woff2",
    "ttf",
    "otf",
    "eot",
    "mp4",
    "m4v",
    "mov",
    "webm",
    "mp3",
    "m4a",
    "aac",
    "wav",
    "ogg",
    "m3u8",
  ]

  private static func mimeType(in headers: [(String, String)]?) -> String? {
    guard let headers, let value = header("content-type", in: headers) else { return nil }
    let type = value.split(separator: ";", maxSplits: 1).first.map(String.init) ?? value
    let trimmed = type.trimmingCharacters(in: .whitespaces).lowercased()
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func header(_ name: String, in headers: [(String, String)]) -> String? {
    headers.first { $0.0.lowercased() == name }?.1
  }
}
