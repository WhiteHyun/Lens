import Foundation

public enum HTTPBodyText {
  public static func isTextual(_ contentType: ContentType) -> Bool {
    switch contentType {
    case .json, .xml, .html, .formUrlEncoded, .plainText: true
    case .image, .multipartFormData, .binary, .unknown: false
    }
  }

  public static func header(_ name: String, in headers: [(String, String)]) -> String? {
    headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
  }
}
