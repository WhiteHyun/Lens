import Foundation

public enum EditedBodyText {
  public static func message(
    _ text: String,
    headers: [(String, String)],
    heldEncoding: String.Encoding? = nil,
    keepsCharset: Bool = true,
    isSetByHand: (Int) -> Bool = { _ in false },
  ) -> (headers: [(String, String)], body: Data) {
    let contentType = headers.firstIndex { $0.0.caseInsensitiveCompare("Content-Type") == .orderedSame }
    let written = write(
      text,
      contentTypeHeader: contentType.map { headers[$0].1 },
      heldEncoding: keepsCharset ? heldEncoding : .utf8,
      keepsCharset: keepsCharset,
      isTypeSetByHand: contentType.map(isSetByHand) == true,
    )

    var sent = headers
    if let contentType, let changed = written.contentTypeHeader, !isSetByHand(contentType) {
      sent[contentType].1 = changed
    }
    for index in headers.indices.reversed() where !isSetByHand(index) && describesReplacedBytes(headers[index]) {
      sent.remove(at: index)
    }
    return (sent, written.data)
  }

  private static func describesReplacedBytes(_ header: (name: String, value: String)) -> Bool {
    switch header.name.lowercased() {
    case "content-encoding": header.value.trimmingCharacters(in: .whitespaces).lowercased() != "identity"
    case "content-md5", "digest", "content-digest", "repr-digest": true
    default: false
    }
  }

  private static func write(
    _ text: String,
    contentTypeHeader: String?,
    heldEncoding: String.Encoding?,
    keepsCharset: Bool,
    isTypeSetByHand: Bool,
  ) -> (data: Data, contentTypeHeader: String?) {
    let name = contentTypeHeader.flatMap(HTTPCharset.nameRange)
    let declared = contentTypeHeader.flatMap { header in name.flatMap { HTTPCharset.encoding(named: header[$0]) } }
    let encoding: String.Encoding? =
      if heldEncoding == .isoLatin1, !isTypeSetByHand {
        .isoLatin1
      } else if let declared, keepsCharset || declared == .utf8 {
        declared
      } else if name == nil {
        heldEncoding ?? .utf8
      } else if heldEncoding == .utf8 {
        .ascii
      } else {
        heldEncoding
      }
    if let encoding, let data = text.data(using: encoding) {
      return (data, nil)
    }

    guard var header = contentTypeHeader else { return (Data(text.utf8), nil) }
    if let name {
      header.replaceSubrange(name, with: "utf-8")
    } else {
      header += "; charset=utf-8"
    }
    return (Data(text.utf8), header)
  }
}
