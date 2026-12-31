import Foundation
import libzstd
import SwiftBrotli
import Testing
import zlib
@testable import ProxyEngine

struct ContentEncodingDecoderTests {
  @Test
  func `gzip payloads are decoded`() throws {
    let original = Data("hello from gzip".utf8)
    let compressed = try compressZlib(original, windowBits: 31)

    let decoded = try ContentEncodingDecoder.decode(compressed, using: "gzip")

    #expect(decoded == original)
  }

  @Test
  func `gzip members that follow each other are all decoded`() throws {
    let members = try gzip(Data("one ".utf8)) + gzip(Data("two ".utf8)) + gzip(Data("three".utf8))
    #expect(try ContentEncodingDecoder.decode(members, using: "gzip") == Data("one two three".utf8))
    #expect(try ContentEncodingDecoder.decode(members + Data(count: 8), using: "gzip") == Data("one two three".utf8))
    #expect(throws: ContentEncodingDecoder.DecodeError.decompressionFailed("gzip")) {
      try ContentEncodingDecoder.decode(members.dropLast(4), using: "gzip")
    }
  }

  @Test
  func `gzip members count together toward the limit`() throws {
    let member = try gzip(Data(count: 60))
    #expect(try ContentEncodingDecoder.decode(member + member, using: "gzip", maxOutputSize: 120).count == 120)
    #expect(throws: ContentEncodingDecoder.DecodeError.outputSizeLimitExceeded) {
      try ContentEncodingDecoder.decode(member + member, using: "gzip", maxOutputSize: 100)
    }
  }

  @Test
  func `deflate payloads are decoded`() throws {
    let original = Data("hello from deflate".utf8)
    let compressed = try compressZlib(original, windowBits: -15)

    let decoded = try ContentEncodingDecoder.decode(compressed, using: "deflate")

    #expect(decoded == original)
  }

  @Test
  func `brotli payloads are decoded`() throws {
    let original = Data(String(repeating: "brotli-response-", count: 8192).utf8)
    let compressed = try compressBrotli(original)

    let decoded = try ContentEncodingDecoder.decode(compressed, using: "br")

    #expect(decoded == original)
  }

  @Test
  func `zstd payloads are decoded`() throws {
    let original = Data(String(repeating: "zstd-response-", count: 8192).utf8)
    let compressed = try compressZstd(original)

    let decoded = try ContentEncodingDecoder.decode(compressed, using: "zstd")

    #expect(decoded == original)
  }

  @Test
  func `unsupported encoding throws unsupported error`() {
    #expect(throws: ContentEncodingDecoder.DecodeError.unsupportedEncoding("compress")) {
      try ContentEncodingDecoder.decode(Data(), using: "compress")
    }
  }

  @Test
  func `corrupt gzip data throws decompression failed`() {
    let garbage = Data([0xFF, 0xFE, 0x00, 0x01, 0x02])
    #expect(throws: ContentEncodingDecoder.DecodeError.self) {
      try ContentEncodingDecoder.decode(garbage, using: "gzip")
    }
  }

  @Test
  func `corrupt deflate data throws decompression failed`() {
    let garbage = Data([0xAA, 0xBB, 0xCC, 0xDD])
    #expect(throws: ContentEncodingDecoder.DecodeError.self) {
      try ContentEncodingDecoder.decode(garbage, using: "deflate")
    }
  }

  @Test
  func `corrupt brotli data throws decompression failed`() {
    let garbage = Data([0xFF, 0xFE, 0x00, 0x01])
    #expect(throws: ContentEncodingDecoder.DecodeError.decompressionFailed("br")) {
      try ContentEncodingDecoder.decode(garbage, using: "br")
    }
  }

  @Test
  func `corrupt zstd data throws decompression failed`() {
    let garbage = Data([0xFF, 0xFE, 0x00, 0x01])
    #expect(throws: ContentEncodingDecoder.DecodeError.self) {
      try ContentEncodingDecoder.decode(garbage, using: "zstd")
    }
  }

  @Test
  func `case insensitive encoding names are handled`() throws {
    let original = Data("case test".utf8)
    let compressed = try compressZlib(original, windowBits: 31)

    let decoded = try ContentEncodingDecoder.decode(compressed, using: "GZIP")
    #expect(decoded == original)

    let decoded2 = try ContentEncodingDecoder.decode(compressed, using: "X-Gzip")
    #expect(decoded2 == original)
  }

  private func compressBrotli(_ data: Data) throws -> Data {
    let encoder = Brotli()
    switch encoder.compress(data, quality: 4, lgwin: Brotli.defaultWindow, mode: .text) {
    case let .success(compressed):
      return compressed
    case .failure:
      throw CompressionError.brotli
    }
  }

  private func compressZstd(_ data: Data) throws -> Data {
    var output = Data(count: ZSTD_compressBound(data.count))

    let compressedSize = try data.withUnsafeBytes { inputBuffer -> Int in
      guard let inputBaseAddress = inputBuffer.baseAddress else {
        return 0
      }

      return try output.withUnsafeMutableBytes { outputBuffer -> Int in
        guard let outputBaseAddress = outputBuffer.baseAddress else {
          return 0
        }

        let result = ZSTD_compress(outputBaseAddress, outputBuffer.count, inputBaseAddress, inputBuffer.count, 3)
        guard ZSTD_isError(result) == 0 else {
          throw CompressionError.zstd(String(cString: ZSTD_getErrorName(result)))
        }

        return result
      }
    }

    output.count = compressedSize
    return output
  }

  private func compressZlib(_ data: Data, windowBits: Int32) throws -> Data {
    var stream = z_stream()
    stream.zalloc = nil
    stream.zfree = nil
    stream.opaque = nil

    let initResult = deflateInit2_(
      &stream,
      Z_DEFAULT_COMPRESSION,
      Z_DEFLATED,
      windowBits,
      8,
      Z_DEFAULT_STRATEGY,
      ZLIB_VERSION,
      Int32(MemoryLayout<z_stream>.size),
    )

    guard initResult == Z_OK else {
      throw CompressionError.zlib(initResult)
    }

    defer {
      deflateEnd(&stream)
    }

    return try data.withUnsafeBytes { rawBuffer in
      guard let inputBaseAddress = rawBuffer.baseAddress else {
        return Data()
      }

      stream.next_in = UnsafeMutablePointer(mutating: inputBaseAddress.assumingMemoryBound(to: Bytef.self))
      stream.avail_in = uInt(rawBuffer.count)

      let chunkSize = 64 * 1024
      var output = Data()
      var status: Int32 = Z_OK

      repeat {
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        status = chunk.withUnsafeMutableBytes { outputBuffer in
          stream.next_out = outputBuffer.baseAddress?.assumingMemoryBound(to: Bytef.self)
          stream.avail_out = uInt(outputBuffer.count)
          return deflate(&stream, Z_FINISH)
        }

        if status != Z_OK, status != Z_STREAM_END {
          throw CompressionError.zlib(status)
        }

        let bytesProduced = chunkSize - Int(stream.avail_out)
        if bytesProduced > 0 {
          output.append(contentsOf: chunk.prefix(bytesProduced))
        }
      } while status != Z_STREAM_END

      return output
    }
  }

  private enum CompressionError: Error {
    case brotli
    case zlib(Int32)
    case zstd(String)
  }
}
