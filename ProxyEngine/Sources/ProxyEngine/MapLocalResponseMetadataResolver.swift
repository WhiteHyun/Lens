import Foundation

public enum MapLocalContentTypeSource: Sendable, Equatable {
  case customHeader
  case explicitOverride
  case inferred

  public var isAutomatic: Bool {
    self == .inferred
  }
}

public struct MapLocalResolvedResponseMetadata: Sendable, Equatable {
  public let contentType: String
  public let contentTypeSource: MapLocalContentTypeSource

  public init(contentType: String, contentTypeSource: MapLocalContentTypeSource) {
    self.contentType = contentType
    self.contentTypeSource = contentTypeSource
  }
}

public enum MapLocalResponseMetadataResolver {
  public static func resolve(for rule: MapLocalRule) -> MapLocalResolvedResponseMetadata {
    if
      let contentTypeHeader = rule.responseHeaders.first(where: {
        $0.0.caseInsensitiveCompare("Content-Type") == .orderedSame
      })?.1.trimmingCharacters(in: .whitespacesAndNewlines), !contentTypeHeader.isEmpty {
      return MapLocalResolvedResponseMetadata(
        contentType: contentTypeHeader,
        contentTypeSource: .customHeader,
      )
    }

    if
      let explicitContentType = rule.responseContentType?.trimmingCharacters(in: .whitespacesAndNewlines),
      !explicitContentType.isEmpty {
      return MapLocalResolvedResponseMetadata(
        contentType: explicitContentType,
        contentTypeSource: .explicitOverride,
      )
    }

    let inferredContentType: String =
      switch rule.responseSource {
      case .localFile:
        MapLocalEngine.mimeType(forExtension: URL(fileURLWithPath: rule.localPath).pathExtension)
      case .inlineBody:
        MapLocalEngine.mimeType(fromBody: rule.responseBody ?? "")
      }

    return MapLocalResolvedResponseMetadata(
      contentType: inferredContentType,
      contentTypeSource: .inferred,
    )
  }
}
