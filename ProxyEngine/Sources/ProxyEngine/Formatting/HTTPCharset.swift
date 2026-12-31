import Foundation

public enum HTTPCharset {
  public static func encoding(forContentTypeHeader header: String?) -> String.Encoding {
    guard let header, let name = nameRange(in: header) else { return .utf8 }
    return encoding(named: header[name]) ?? .utf8
  }

  static func nameRange(in header: String) -> Range<String.Index>? {
    guard let label = header.range(of: "charset=", options: .caseInsensitive) else { return nil }
    return label.upperBound ..< (header[label.upperBound...].firstIndex(of: ";") ?? header.endIndex)
  }

  static func encoding(named name: some StringProtocol) -> String.Encoding? {
    let charset = name.lowercased()
      .trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: "\"", with: "")

    switch charset {
    case "utf-8", "utf8":
      return .utf8

    case "iso-8859-1", "latin1":
      return .isoLatin1

    case "windows-1252", "cp1252":
      return .windowsCP1252

    case "euc-kr":
      return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
      ))

    case "euc-jp":
      return .japaneseEUC

    case "shift_jis", "shift-jis", "sjis":
      return .shiftJIS

    case "gbk", "gb2312", "gb18030":
      return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
      ))

    case "big5":
      return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.big5.rawValue)
      ))

    default:
      return nil
    }
  }

  public static func decodedString(_ data: Data, contentTypeHeader: String?) -> String? {
    decoded(data, contentTypeHeader: contentTypeHeader)?.text
  }

  public static func decoded(
    _ data: Data,
    contentTypeHeader: String?,
  ) -> (text: String, encoding: String.Encoding)? {
    let declared = encoding(forContentTypeHeader: contentTypeHeader)
    for encoding in declared == .utf8 ? [.utf8, .isoLatin1] : [declared, .utf8, .isoLatin1] {
      if let text = String(data: data, encoding: encoding) {
        return (text, encoding)
      }
    }
    return nil
  }
}
