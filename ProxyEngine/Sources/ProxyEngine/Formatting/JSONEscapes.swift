import Foundation

enum JSONEscapes {
  private static let backslash: UInt8 = .init(ascii: "\\")

  static func decodingUnicode(in text: Data) -> Data? {
    text.withUnsafeBytes { decodingUnicode(in: $0) }
  }

  private static func decodingUnicode(in text: UnsafeRawBufferPointer) -> Data? {
    var result: [UInt8]?
    var copied = 0
    var index = 0
    while let found = firstBackslash(in: text, from: index) {
      guard let (scalar, length) = scalar(in: text, at: found) else {
        index = found + 2
        continue
      }
      if result == nil {
        result = []
        result?.reserveCapacity(text.count)
      }
      result?.append(contentsOf: text[copied ..< found])
      result?.append(contentsOf: UTF8.encode(scalar)!)
      index = found + length
      copied = index
    }
    guard var result else { return nil }
    result.append(contentsOf: text[copied...])
    return Data(result)
  }

  private static func firstBackslash(in text: UnsafeRawBufferPointer, from start: Int) -> Int? {
    guard start < text.count, let base = text.baseAddress else { return nil }
    guard let found = memchr(base + start, Int32(backslash), text.count - start) else { return nil }
    return UnsafeRawPointer(found) - base
  }

  private static func scalar(in text: UnsafeRawBufferPointer, at offset: Int) -> (Unicode.Scalar, length: Int)? {
    guard let first = codeUnit(in: text, at: offset) else { return nil }
    if let scalar = Unicode.Scalar(first) {
      return (scalar, 6)
    }
    guard
      UTF16.isLeadSurrogate(first), let second = codeUnit(in: text, at: offset + 6), UTF16.isTrailSurrogate(second),
      let scalar = Unicode.Scalar(0x10000 + (UInt32(first) - 0xD800) << 10 + (UInt32(second) - 0xDC00))
    else { return nil }
    return (scalar, 12)
  }

  private static func codeUnit(in text: UnsafeRawBufferPointer, at offset: Int) -> UInt16? {
    guard offset + 6 <= text.count, text[offset] == backslash, text[offset + 1] == UInt8(ascii: "u") else { return nil }
    var value: UInt16 = 0
    for byte in text[(offset + 2) ..< (offset + 6)] {
      let digit: UInt8
      switch byte {
      case UInt8(ascii: "0") ... UInt8(ascii: "9"): digit = byte - UInt8(ascii: "0")
      case UInt8(ascii: "a") ... UInt8(ascii: "f"): digit = byte - UInt8(ascii: "a") + 10
      case UInt8(ascii: "A") ... UInt8(ascii: "F"): digit = byte - UInt8(ascii: "A") + 10
      default: return nil
      }
      value = value << 4 | UInt16(digit)
    }
    return value
  }
}
