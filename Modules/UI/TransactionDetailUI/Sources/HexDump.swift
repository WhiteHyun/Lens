import DesignTokens
import SwiftUI

nonisolated struct HexDump: Equatable, Sendable {
  static let bodyLength = 4096
  private static let lineLength = 16
  private static let digits: [UInt8] = Array("0123456789abcdef".utf8)

  let text: String
  let shownLength: Int
  let length: Int

  init(_ bytes: Data) {
    let shown = Array(bytes.prefix(Self.bodyLength))
    let starts = stride(from: 0, to: shown.count, by: Self.lineLength)
    text = starts
      .map { Self.line(shown[$0 ..< min($0 + Self.lineLength, shown.count)]) }
      .joined(separator: "\n")
    shownLength = shown.count
    length = bytes.count
  }

  private static func line(_ bytes: ArraySlice<UInt8>) -> String {
    let offset = String(bytes.startIndex, radix: 16)
    var line = Array(repeating: UInt8(ascii: "0"), count: max(0, 8 - offset.utf8.count))
    line += Array(offset.utf8) + [UInt8(ascii: ":")]
    for byte in bytes {
      line += [UInt8(ascii: " "), digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]]
    }
    let missing = bytes.startIndex == 0 ? 0 : lineLength - bytes.count
    line += Array(repeating: UInt8(ascii: " "), count: missing * 3 + 2)
    line += bytes.map { (0x20 ... 0x7E).contains($0) ? $0 : UInt8(ascii: ".") }
    return String(decoding: line, as: UTF8.self)
  }
}

struct HexDumpView: View {
  let dump: HexDump

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text(verbatim: dump.text)
        .font(.appMonoSmall)
        .textSelection(.enabled)
      if dump.shownLength < dump.length {
        Text("First \(Self.size(dump.shownLength)) of \(Self.size(dump.length))")
          .font(.appCaption)
          .foregroundStyle(.secondary)
      }
    }
    .fixedSize()
  }

  private static func size(_ count: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
  }
}
