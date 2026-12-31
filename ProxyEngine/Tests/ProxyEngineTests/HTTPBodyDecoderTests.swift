import Foundation
import Testing
import zlib
@testable import ProxyEngine

@MainActor
struct HTTPBodyDecoderTests {
  @Test
  func `gzip encoded JSON is decoded and classified as JSON`() throws {
    let original = Data(#"{"message":"hello"}"#.utf8)
    let compressed = try compress(original, format: .gzip)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .unknown,
        contentTypeHeader: "application/problem+json; charset=utf-8",
        contentEncodingHeader: "gzip",
      )
    )

    #expect(result.renderableData == original)
    #expect(result.contentType == .json)
    #expect(result.status == .decoded(["gzip"], inferred: false))
  }

  @Test
  func `deflate encoded text is decoded and sniffed as plain text`() throws {
    let original = Data("hello=world&message=Lens rocks".utf8)
    let compressed = try compress(original, format: .rawDeflate)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .unknown,
        contentTypeHeader: nil,
        contentEncodingHeader: "deflate",
      )
    )

    #expect(result.renderableData == original)
    #expect(result.contentType == .plainText)
    #expect(result.status == .decoded(["deflate"], inferred: false))
  }

  @Test
  func `gzip magic bytes are decoded even without header`() throws {
    let original = Data(#"{"ok":true}"#.utf8)
    let compressed = try compress(original, format: .gzip)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .unknown,
        contentTypeHeader: "application/json",
        contentEncodingHeader: nil,
      )
    )

    #expect(result.renderableData == original)
    #expect(result.status == .decoded(["gzip"], inferred: true))
  }

  @Test
  func `brotli encoded JSON is decoded and classified as JSON`() throws {
    let original = Data(#"{"codec":"br"}"#.utf8)
    let compressed = try #require(Data(base64Encoded: "jwaAeyJjb2RlYyI6ImJyIn0D"))

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .unknown,
        contentTypeHeader: "application/json",
        contentEncodingHeader: "br",
      )
    )

    #expect(result.renderableData == original)
    #expect(result.contentType == .json)
    #expect(result.status == .decoded(["br"], inferred: false))
  }

  @Test
  func `zstd encoded JSON is decoded and classified as JSON`() throws {
    let original = Data(#"{"codec":"zstd"}"#.utf8)
    let compressed = try #require(Data(base64Encoded: "KLUv/QRYgQAAeyJjb2RlYyI6InpzdGQiff2VNtQ="))

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .unknown,
        contentTypeHeader: "application/json",
        contentEncodingHeader: "zstd",
      )
    )

    #expect(result.renderableData == original)
    #expect(result.contentType == .json)
    #expect(result.status == .decoded(["zstd"], inferred: false))
  }

  @Test
  func `unsupported content encoding falls back to metadata only`() throws {
    let original = Data("still compressed".utf8)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: original,
        contentType: .unknown,
        contentTypeHeader: "text/plain",
        contentEncodingHeader: "compress",
      )
    )

    #expect(result.renderableData == nil)
    #expect(result.status == .unsupported(["compress"]))
    #expect(result.notice == "Unsupported Content-Encoding: compress.")
  }

  @Test
  func `nil body data returns nil`() {
    let result = HTTPBodyDecoder.inspect(
      bodyData: nil,
      contentType: .json,
      contentTypeHeader: "application/json",
      contentEncodingHeader: nil,
    )
    #expect(result == nil)
  }

  @Test
  func `empty body data returns nil`() {
    let result = HTTPBodyDecoder.inspect(
      bodyData: Data(),
      contentType: .json,
      contentTypeHeader: "application/json",
      contentEncodingHeader: nil,
    )
    #expect(result == nil)
  }

  @Test
  func `uncompressed body returns identity status`() throws {
    let original = Data("plain text body".utf8)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: original,
        contentType: .plainText,
        contentTypeHeader: "text/plain",
        contentEncodingHeader: nil,
      )
    )

    #expect(result.renderableData == original)
    #expect(result.status == .identity)
    #expect(result.notice == nil)
  }

  @Test
  func `corrupt gzip data returns failed status`() throws {
    let garbage = Data([0x00, 0x01, 0x02, 0x03, 0x04])

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: garbage,
        contentType: .unknown,
        contentTypeHeader: nil,
        contentEncodingHeader: "gzip",
      )
    )

    #expect(result.renderableData == nil)
    #expect(result.status == .failed(["gzip"]))
    #expect(result.notice?.contains("Failed") == true)
  }

  @Test
  func `html is sniffed from decoded body when header is plain text`() throws {
    let original = Data(
      """
      <!doctype html>
      <html>
        <head><title>Lens</title></head>
        <body>Hello</body>
      </html>
      """.utf8
    )
    let compressed = try compress(original, format: .gzip)

    let result = try #require(
      HTTPBodyDecoder.inspect(
        bodyData: compressed,
        contentType: .plainText,
        contentTypeHeader: "text/plain; charset=utf-8",
        contentEncodingHeader: "gzip",
      )
    )

    #expect(result.renderableData == original)
    #expect(result.contentType == .html)
  }

  private enum CompressionFormat {
    case gzip
    case rawDeflate

    var windowBits: Int32 {
      switch self {
      case .gzip:
        31
      case .rawDeflate:
        -15
      }
    }
  }

  private func compress(_ data: Data, format: CompressionFormat) throws -> Data {
    var stream = z_stream()
    stream.zalloc = nil
    stream.zfree = nil
    stream.opaque = nil

    let initResult = deflateInit2_(
      &stream,
      Z_DEFAULT_COMPRESSION,
      Z_DEFLATED,
      format.windowBits,
      8,
      Z_DEFAULT_STRATEGY,
      ZLIB_VERSION,
      Int32(MemoryLayout<z_stream>.size),
    )

    guard initResult == Z_OK else {
      throw CompressionError.initFailed(initResult)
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
          throw CompressionError.deflateFailed(status)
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
    case initFailed(Int32)
    case deflateFailed(Int32)
  }
}
