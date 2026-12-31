import CBrotli
import Foundation
import libzstd
import zlib

struct CompressedSSEFixture {
  static let encodings = ["gzip", "deflate", "br", "zstd"]
  static let firstEvent: Data = .init("data: first 안녕\r\n\r\n".utf8)
  static let lastEvent: Data = .init("data: second\n\n".utf8)
  let first: Data
  let last: Data

  init(encoding: String) throws {
    let chunks: [Data]
    switch encoding {
    case "gzip", "deflate", "raw-deflate":
      chunks = try Self.zlibChunks(windowBits: encoding == "gzip" ? 31 : (encoding == "deflate" ? 15 : -15))
    case "br": chunks = try Self.brotliChunks()
    case "zstd": chunks = try Self.zstdChunks()
    default: throw FixtureError.compression
    }
    first = chunks[0]
    last = chunks[1]
  }

  private enum FixtureError: Error { case compression }

  private static func zlibChunks(windowBits: Int32) throws -> [Data] {
    let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    stream.initialize(to: z_stream())
    defer { stream.deinitialize(count: 1); stream.deallocate() }
    guard
      deflateInit2_(
        stream,
        6,
        Z_DEFLATED,
        windowBits,
        8,
        Z_DEFAULT_STRATEGY,
        ZLIB_VERSION,
        Int32(MemoryLayout<z_stream>.size),
      ) == Z_OK
    else { throw FixtureError.compression }
    defer { deflateEnd(stream) }
    return try [firstEvent, lastEvent].enumerated().map { index, data in
      try data.withUnsafeBytes { input in
        stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.pointee.avail_in = uInt(input.count)
        var output = [UInt8](repeating: 0, count: 4096)
        let status = output.withUnsafeMutableBytes { buffer in
          stream.pointee.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
          stream.pointee.avail_out = uInt(buffer.count)
          return deflate(stream, index == 0 ? Z_SYNC_FLUSH : Z_FINISH)
        }
        guard status == (index == 0 ? Z_OK : Z_STREAM_END) else { throw FixtureError.compression }
        return Data(output.prefix(output.count - Int(stream.pointee.avail_out)))
      }
    }
  }

  private static func brotliChunks() throws -> [Data] {
    guard let stream = BrotliEncoderCreateInstance(nil, nil, nil) else { throw FixtureError.compression }
    defer { BrotliEncoderDestroyInstance(stream) }
    return try [firstEvent, lastEvent].enumerated().map { index, data in
      try data.withUnsafeBytes { input in
        var nextIn = input.bindMemory(to: UInt8.self).baseAddress
        var availableIn = input.count
        var output = [UInt8](repeating: 0, count: 4096)
        var availableOut = output.count
        let success = output.withUnsafeMutableBytes { buffer in
          var nextOut = buffer.bindMemory(to: UInt8.self).baseAddress
          return BrotliEncoderCompressStream(
            stream,
            index == 0 ? BROTLI_OPERATION_FLUSH : BROTLI_OPERATION_FINISH,
            &availableIn,
            &nextIn,
            &availableOut,
            &nextOut,
            nil,
          )
        }
        guard success != 0, availableIn == 0, BrotliEncoderHasMoreOutput(stream) == 0 else { throw FixtureError.compression }
        return Data(output.prefix(output.count - availableOut))
      }
    }
  }

  private static func zstdChunks() throws -> [Data] {
    guard let stream = ZSTD_createCStream() else { throw FixtureError.compression }
    defer { ZSTD_freeCStream(stream) }
    guard ZSTD_isError(ZSTD_initCStream(stream, 3)) == 0 else { throw FixtureError.compression }
    return try [firstEvent, lastEvent].enumerated().map { index, data in
      try data.withUnsafeBytes { input in
        var source = ZSTD_inBuffer(src: input.baseAddress, size: input.count, pos: 0)
        var output = [UInt8](repeating: 0, count: 4096)
        return try output.withUnsafeMutableBytes { buffer in
          var destination = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
          let remaining = ZSTD_compressStream2(stream, &destination, &source, index == 0 ? ZSTD_e_flush : ZSTD_e_end)
          guard remaining == 0, source.pos == source.size else { throw FixtureError.compression }
          return Data(buffer.prefix(destination.pos))
        }
      }
    }
  }
}
