import Foundation
import libzstd
import SwiftBrotli
import zlib

public enum ContentEncodingDecoder {
  public static let defaultMaxOutputSize = 256 * 1024 * 1024

  public enum DecodeError: Error, Equatable {
    case unsupportedEncoding(String)
    case decompressionFailed(String)
    case outputSizeLimitExceeded
  }

  public static func decode(
    _ data: Data,
    using encoding: String,
    maxOutputSize: Int = defaultMaxOutputSize,
  ) throws -> Data {
    switch encoding.lowercased() {
    case "gzip", "x-gzip":
      return try inflate(data, windowBitsCandidates: [47, 31], encoding: encoding, maxOutputSize: maxOutputSize)
    case "deflate":
      return try inflate(data, windowBitsCandidates: [47, -15], encoding: encoding, maxOutputSize: maxOutputSize)
    case "br":
      return try decodeBrotli(data, maxOutputSize: maxOutputSize)
    case "zstd":
      return try decodeZstd(data, maxOutputSize: maxOutputSize)
    default:
      throw DecodeError.unsupportedEncoding(encoding)
    }
  }

  private static func decodeBrotli(_ data: Data, maxOutputSize hardLimit: Int) throws -> Data {
    let decoder = Brotli()
    var maximumSize = min(hardLimit, max(1 * 1024 * 1024, min(data.count * 8, 32 * 1024 * 1024)))

    while maximumSize <= hardLimit {
      switch decoder.decompress(data, maximumDecompressedSize: maximumSize) {
      case let .success(decoded):
        return decoded
      case .failure:
        if maximumSize == hardLimit {
          throw hardLimit < defaultMaxOutputSize
            ? DecodeError.outputSizeLimitExceeded
            : DecodeError.decompressionFailed("br")
        }
        maximumSize = min(maximumSize * 2, hardLimit)
      }
    }

    throw DecodeError.decompressionFailed("br")
  }

  private static func decodeZstd(_ data: Data, maxOutputSize: Int) throws -> Data {
    guard let stream = ZSTD_createDStream() else {
      throw DecodeError.decompressionFailed("zstd")
    }

    defer {
      ZSTD_freeDStream(stream)
    }

    let initialResult = ZSTD_initDStream(stream)
    guard ZSTD_isError(initialResult) == 0 else {
      throw DecodeError.decompressionFailed(zstdErrorMessage(for: initialResult))
    }

    let chunkSize = max(64 * 1024, Int(ZSTD_DStreamOutSize()))
    var output = Data()

    return try data.withUnsafeBytes { inputBuffer in
      guard let inputBaseAddress = inputBuffer.baseAddress else {
        return Data()
      }

      var input = ZSTD_inBuffer(src: inputBaseAddress, size: inputBuffer.count, pos: 0)
      var remaining = initialResult

      while input.pos < input.size || remaining > 0 {
        let previousInputPosition = input.pos
        let previousOutputCount = output.count
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        let producedBytes = try chunk.withUnsafeMutableBytes { outputBuffer -> (remaining: Int, produced: Int) in
          var out = ZSTD_outBuffer(
            dst: outputBuffer.baseAddress,
            size: outputBuffer.count,
            pos: 0,
          )

          let result = ZSTD_decompressStream(stream, &out, &input)
          guard ZSTD_isError(result) == 0 else {
            throw DecodeError.decompressionFailed(zstdErrorMessage(for: result))
          }

          return (result, out.pos)
        }

        remaining = producedBytes.remaining
        if producedBytes.produced > 0 {
          output.append(contentsOf: chunk.prefix(producedBytes.produced))
        }

        guard output.count <= maxOutputSize else {
          throw DecodeError.outputSizeLimitExceeded
        }

        let consumedInput = input.pos - previousInputPosition
        let producedOutput = output.count - previousOutputCount
        if consumedInput == 0, producedOutput == 0, remaining > 0 {
          throw DecodeError.decompressionFailed("zstd")
        }
      }

      return output
    }
  }

  private static func inflate(
    _ data: Data,
    windowBitsCandidates: [Int32],
    encoding: String,
    maxOutputSize: Int,
  ) throws -> Data {
    var lastError: Error = DecodeError.decompressionFailed(encoding)

    for windowBits in windowBitsCandidates {
      do {
        return try inflate(data, windowBits: windowBits, encoding: encoding, maxOutputSize: maxOutputSize)
      } catch DecodeError.outputSizeLimitExceeded {
        throw DecodeError.outputSizeLimitExceeded
      } catch {
        lastError = error
      }
    }

    throw lastError
  }

  private static func inflate(
    _ data: Data,
    windowBits: Int32,
    encoding: String,
    maxOutputSize: Int,
  ) throws -> Data {
    var stream = z_stream()
    stream.zalloc = nil
    stream.zfree = nil
    stream.opaque = nil

    let initResult = inflateInit2_(
      &stream,
      windowBits,
      ZLIB_VERSION,
      Int32(MemoryLayout<z_stream>.size),
    )

    guard initResult == Z_OK else {
      throw DecodeError.decompressionFailed(encoding)
    }

    defer {
      inflateEnd(&stream)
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
          return zlib.inflate(&stream, Z_NO_FLUSH)
        }

        if status != Z_OK, status != Z_STREAM_END {
          throw DecodeError.decompressionFailed(encoding)
        }

        let bytesProduced = chunkSize - Int(stream.avail_out)
        if bytesProduced > 0 {
          output.append(contentsOf: chunk.prefix(bytesProduced))
        }

        guard output.count <= maxOutputSize else {
          throw DecodeError.outputSizeLimitExceeded
        }

        if status == Z_STREAM_END, stream.avail_in >= 2, stream.next_in[0] == 0x1F, stream.next_in[1] == 0x8B {
          status = inflateReset(&stream)
        }
      } while status != Z_STREAM_END

      return output
    }
  }

  private static func zstdErrorMessage(for code: Int) -> String {
    guard let errorName = ZSTD_getErrorName(code) else {
      return "zstd"
    }

    return "zstd: \(String(cString: errorName))"
  }
}
