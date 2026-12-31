import Foundation
import libzstd
import Testing
@testable import ProxyEngine

struct StreamingContentDecoderTests {
  @Test(arguments: CompressedSSEFixture.encodings + ["raw-deflate"])
  func `single byte chunks produce the first event without compression EOF`(encoding: String) throws {
    let fixture = try CompressedSSEFixture(encoding: encoding)
    let decoder = try StreamingContentDecoder(encodings: [encoding == "raw-deflate" ? "deflate" : encoding])
    var decoded = Data()
    for byte in fixture.first {
      try decoder.decode(Data([byte])) { decoded.append($0) }
    }
    #expect(decoded == CompressedSSEFixture.firstEvent)
    #expect(throws: ContentEncodingDecoder.DecodeError.self) { try decoder.finish() }
    for byte in fixture.last {
      try decoder.decode(Data([byte])) { decoded.append($0) }
    }
    try decoder.finish()
    #expect(decoded == CompressedSSEFixture.firstEvent + CompressedSSEFixture.lastEvent)
  }

  @Test(arguments: ["gzip", "zstd"])
  func `consecutive compressed frames survive network boundaries`(encoding: String) throws {
    let fixture = try CompressedSSEFixture(encoding: encoding)
    let decoder = try StreamingContentDecoder(encodings: [encoding])
    var decoded = Data()
    try decoder.decode(fixture.first + fixture.last + fixture.first) { decoded.append($0) }
    try decoder.decode(fixture.last) { decoded.append($0) }
    try decoder.finish()
    let message = CompressedSSEFixture.firstEvent + CompressedSSEFixture.lastEvent
    #expect(decoded == message + message)
  }

  @Test
  func `corrupt gzip trailer fails instead of completing successfully`() throws {
    let fixture = try CompressedSSEFixture(encoding: "gzip")
    let decoder = try StreamingContentDecoder(encodings: ["gzip"])
    try decoder.decode(fixture.first) { _ in }
    var last = fixture.last
    last[last.endIndex - 1] ^= 0xFF
    #expect(throws: ContentEncodingDecoder.DecodeError.self) {
      try decoder.decode(last) { _ in }
    }
  }

  @Test
  func `unknown encodings are rejected before forwarding rewritten headers`() {
    #expect(throws: ContentEncodingDecoder.DecodeError.unsupportedEncoding("unknown")) {
      try StreamingContentDecoder(encodings: ["unknown"])
    }
  }

  @Test(arguments: [65536, 131_072])
  func `zstd completion on a full output chunk remains complete`(size: Int) throws {
    let source = Data(repeating: 97, count: size)
    var compressed = Data(count: ZSTD_compressBound(size))
    let count = source.withUnsafeBytes { input in
      compressed.withUnsafeMutableBytes { output in
        ZSTD_compress(output.baseAddress, output.count, input.baseAddress, input.count, 3)
      }
    }
    #expect(ZSTD_isError(count) == 0)
    compressed.count = count
    let decoder = try StreamingContentDecoder(encodings: ["zstd"])
    var decoded = Data()
    try decoder.decode(compressed) { decoded.append($0) }
    try decoder.finish()
    #expect(decoded == source)
  }
}
