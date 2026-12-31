import Foundation

public enum HTTPBodyDecoder {
  public struct DecodedBody: Equatable, Sendable {
    public let rawData: Data
    public let renderedData: Data
    public let contentType: ContentType
    public let status: Status

    public var renderableData: Data? {
      switch status {
      case .identity, .decoded:
        renderedData
      case .unsupported, .failed:
        nil
      }
    }

    public var notice: String? {
      switch status {
      case .identity:
        return nil

      case let .decoded(encodings, inferred):
        let source = inferred ? " (inferred from bytes)" : ""
        return "Decoded \(encodings.joined(separator: ", ")) content-encoding\(source)."

      case let .unsupported(encodings):
        return "Unsupported Content-Encoding: \(encodings.joined(separator: ", "))."

      case let .failed(encodings):
        return "Failed to decode Content-Encoding: \(encodings.joined(separator: ", "))."
      }
    }
  }

  public enum Status: Equatable, Sendable {
    case identity
    case decoded([String], inferred: Bool)
    case unsupported([String])
    case failed([String])
  }

  public static func inspect(
    bodyData: Data?,
    contentType: ContentType,
    contentTypeHeader: String?,
    contentEncodingHeader: String?,
    maxDecodedSize: Int = ContentEncodingDecoder.defaultMaxOutputSize,
  ) -> DecodedBody? {
    guard let bodyData, !bodyData.isEmpty else { return nil }

    let parsedEncodings = parseContentEncodings(contentEncodingHeader)
    let encodings: [String]
    let inferredEncoding: Bool

    if parsedEncodings.isEmpty, isLikelyGzip(bodyData) {
      encodings = ["gzip"]
      inferredEncoding = true
    } else {
      encodings = parsedEncodings
      inferredEncoding = false
    }

    let decoding = decode(
      bodyData,
      encodings: encodings,
      inferredEncoding: inferredEncoding,
      maxDecodedSize: maxDecodedSize,
    )
    let resolvedContentType = resolveContentType(
      contentTypeHeader: contentTypeHeader,
      fallbackContentType: contentType,
      bodyData: decoding.renderedData,
    )

    return DecodedBody(
      rawData: bodyData,
      renderedData: decoding.renderedData,
      contentType: resolvedContentType,
      status: decoding.status,
    )
  }

  public static func searchableData(
    bodyData: Data?,
    contentTypeHeader: String?,
    contentEncodingHeader: String?,
    maxDecodedSize: Int = ContentEncodingDecoder.defaultMaxOutputSize,
  ) -> Data? {
    guard let bodyData, !bodyData.isEmpty else { return nil }
    switch ContentType(from: contentTypeHeader) {
    case .image, .multipartFormData, .binary:
      return nil
    case .json, .xml, .html, .formUrlEncoded, .plainText, .unknown:
      break
    }

    let parsedEncodings = parseContentEncodings(contentEncodingHeader)
    let encodings = parsedEncodings.isEmpty && isLikelyGzip(bodyData) ? ["gzip"] : parsedEncodings
    let decoding = decode(bodyData, encodings: encodings, inferredEncoding: false, maxDecodedSize: maxDecodedSize)
    switch decoding.status {
    case .unsupported, .failed:
      return nil
    case .identity, .decoded:
      break
    }
    if ContentType(from: contentTypeHeader) == .unknown, !isProbablyText(decoding.renderedData) {
      return nil
    }
    return decoding.renderedData
  }

  static func parseContentEncodings(_ header: String?) -> [String] {
    guard let header else { return [] }

    return header
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty && $0 != "identity" }
  }

  private static func decode(
    _ data: Data,
    encodings: [String],
    inferredEncoding: Bool,
    maxDecodedSize: Int,
  ) -> (renderedData: Data, status: Status) {
    guard !encodings.isEmpty else {
      return (data, .identity)
    }

    var renderedData = data

    for encoding in encodings.reversed() {
      do {
        renderedData = try ContentEncodingDecoder.decode(renderedData, using: encoding, maxOutputSize: maxDecodedSize)
      } catch let error as ContentEncodingDecoder.DecodeError {
        switch error {
        case .unsupportedEncoding:
          return (data, .unsupported(encodings))
        case .decompressionFailed, .outputSizeLimitExceeded:
          return (data, .failed(encodings))
        }
      } catch {
        return (data, .failed(encodings))
      }
    }

    return (renderedData, .decoded(encodings, inferred: inferredEncoding))
  }

  private static func resolveContentType(
    contentTypeHeader: String?,
    fallbackContentType: ContentType,
    bodyData: Data,
  ) -> ContentType {
    let headerContentType = ContentType(from: contentTypeHeader)
    if headerContentType == .plainText, isProbablyHTML(bodyData) {
      return .html
    }

    if headerContentType != .unknown {
      return headerContentType
    }

    if fallbackContentType == .plainText, isProbablyHTML(bodyData) {
      return .html
    }

    if fallbackContentType != .unknown {
      return fallbackContentType
    }

    if JSONPrettyPrinter.prettyPrint(bodyData) != nil {
      return .json
    }

    if isProbablyHTML(bodyData) {
      return .html
    }

    if isProbablyText(bodyData) {
      return .plainText
    }

    return .binary
  }

  private static func isLikelyGzip(_ data: Data) -> Bool {
    data.count >= 3 && data[0] == 0x1F && data[1] == 0x8B && data[2] == 0x08
  }

  public static func isProbablyText(_ data: Data) -> Bool {
    let sample = data.prefix(1024)
    guard !sample.isEmpty else { return true }

    let disallowedControlBytes = sample.count { byte in
      byte == 0 || (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D)
    }

    return Double(disallowedControlBytes) / Double(sample.count) < 0.05
  }

  private static func isProbablyHTML(_ data: Data) -> Bool {
    guard isProbablyText(data) else { return false }

    let sample = Data(data.prefix(2048))
    let text = String(data: sample, encoding: .utf8)
      ?? String(data: sample, encoding: .isoLatin1)
      ?? ""

    let normalized = text
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()

    guard !normalized.isEmpty else { return false }

    return normalized.hasPrefix("<!doctype html")
      || normalized.hasPrefix("<html")
      || (normalized.contains("<head") && normalized.contains("<body"))
  }
}
