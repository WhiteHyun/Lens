import BrotliStreamingSupport
import CBrotli
import Foundation
import libzstd
import zlib

final class StreamingContentDecoder {
  private let stages: [any ContentDecodingStream]

  init(encodings: [String]) throws {
    stages = try encodings.flatMap { $0.split(separator: ",") }
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
      .filter { !$0.isEmpty && $0 != "identity" }.reversed().map { encoding in
        switch encoding {
        case "gzip", "x-gzip", "deflate": try ZlibContentStream(encoding: encoding)
        case "br": try BrotliContentStream()
        case "zstd": try ZstdContentStream()
        default: throw ContentEncodingDecoder.DecodeError.unsupportedEncoding(encoding)
        }
      }
  }

  func decode(_ data: Data, emit: (Data) throws -> Void) throws {
    try decode(data, at: 0, emit: emit)
  }

  private func decode(_ data: Data, at index: Int, emit: (Data) throws -> Void) throws {
    guard index < stages.count else { try emit(data); return }
    try stages[index].decode(data) { try decode($0, at: index + 1, emit: emit) }
  }

  func finish() throws {
    for stage in stages where !stage.isComplete {
      throw ContentEncodingDecoder.DecodeError.decompressionFailed("Truncated compressed event stream")
    }
  }
}

private protocol ContentDecodingStream: AnyObject {
  var isComplete: Bool { get }
  func decode(_ data: Data, emit: (Data) throws -> Void) throws
}

private final class ZlibContentStream: ContentDecodingStream {
  private let stream: UnsafeMutablePointer<z_stream> = .allocate(capacity: 1)
  private let encoding: String
  private var initialized = false
  private var prefix: Data = .init()
  private(set) var isComplete = false

  init(encoding: String) throws {
    self.encoding = encoding
    stream.initialize(to: z_stream())
  }

  deinit {
    if initialized {
      inflateEnd(stream)
    }
    stream.deinitialize(count: 1)
    stream.deallocate()
  }

  func decode(_ data: Data, emit: (Data) throws -> Void) throws {
    guard !data.isEmpty else { return }
    if !initialized {
      var input = data
      var windowBits: Int32 = 31
      if encoding == "deflate" {
        input = prefix + data
        guard input.count >= 2 else { prefix = input; return }
        let bytes = Array(input.prefix(2))
        let wrapped = bytes[0] & 0x0F == 8 && bytes[0] >> 4 <= 7
          && (Int(bytes[0]) * 256 + Int(bytes[1])) % 31 == 0
        windowBits = wrapped ? 15 : -15
        prefix.removeAll()
      }
      guard inflateInit2_(stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw ContentEncodingDecoder.DecodeError.decompressionFailed(encoding)
      }
      initialized = true
      try inflateBytes(input, emit: emit)
    } else {
      try inflateBytes(data, emit: emit)
    }
  }

  private func inflateBytes(_ data: Data, emit: (Data) throws -> Void) throws {
    try data.withUnsafeBytes { input in
      stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
      stream.pointee.avail_in = uInt(input.count)
      defer { stream.pointee.next_in = nil; stream.pointee.next_out = nil }
      repeat {
        if isComplete {
          guard encoding != "deflate", inflateReset(stream) == Z_OK else {
            throw ContentEncodingDecoder.DecodeError.decompressionFailed(encoding)
          }
          isComplete = false
        }
        let previousInput = stream.pointee.avail_in
        var output = [UInt8](repeating: 0, count: 65536)
        let status = output.withUnsafeMutableBytes { buffer in
          stream.pointee.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
          stream.pointee.avail_out = uInt(buffer.count)
          return inflate(stream, Z_NO_FLUSH)
        }
        guard [Z_OK, Z_STREAM_END, Z_BUF_ERROR].contains(status) else {
          throw ContentEncodingDecoder.DecodeError.decompressionFailed(encoding)
        }
        let produced = output.count - Int(stream.pointee.avail_out)
        if produced > 0 {
          try emit(Data(output.prefix(produced)))
        }
        isComplete = status == Z_STREAM_END
        if isComplete, stream.pointee.avail_in == 0 {
          return
        }
        if previousInput == stream.pointee.avail_in, produced == 0 {
          return
        }
      } while stream.pointee.avail_in > 0 || stream.pointee.avail_out == 0
    }
  }
}

private final class BrotliContentStream: ContentDecodingStream {
  private let stream: OpaquePointer
  private(set) var isComplete = false

  init() throws {
    guard let stream = LensBrotliDecoderCreate() else {
      throw ContentEncodingDecoder.DecodeError.decompressionFailed("br")
    }
    self.stream = stream
  }

  deinit { LensBrotliDecoderDestroy(stream) }

  func decode(_ data: Data, emit: (Data) throws -> Void) throws {
    guard !data.isEmpty else { return }
    guard !isComplete else { throw ContentEncodingDecoder.DecodeError.decompressionFailed("br trailing bytes") }
    try data.withUnsafeBytes { input in
      var nextIn = input.bindMemory(to: UInt8.self).baseAddress
      var availableIn = input.count
      while true {
        var output = [UInt8](repeating: 0, count: 65536)
        var availableOut = output.count
        let status = output.withUnsafeMutableBytes { buffer in
          var nextOut = buffer.bindMemory(to: UInt8.self).baseAddress
          return BrotliDecoderDecompressStream(stream, &availableIn, &nextIn, &availableOut, &nextOut, nil)
        }
        guard status != BROTLI_DECODER_RESULT_ERROR else {
          throw ContentEncodingDecoder.DecodeError.decompressionFailed("br")
        }
        if availableOut < output.count {
          try emit(Data(output.prefix(output.count - availableOut)))
        }
        if status == BROTLI_DECODER_RESULT_SUCCESS {
          guard availableIn == 0 else { throw ContentEncodingDecoder.DecodeError.decompressionFailed("br trailing bytes") }
          isComplete = true
          return
        }
        if status == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT {
          return
        }
      }
    }
  }
}

private final class ZstdContentStream: ContentDecodingStream {
  private let stream: OpaquePointer
  private(set) var isComplete = false

  init() throws {
    guard let stream = ZSTD_createDStream() else { throw ContentEncodingDecoder.DecodeError.decompressionFailed("zstd") }
    guard ZSTD_isError(ZSTD_initDStream(stream)) == 0 else {
      ZSTD_freeDStream(stream)
      throw ContentEncodingDecoder.DecodeError.decompressionFailed("zstd")
    }
    self.stream = stream
  }

  deinit { ZSTD_freeDStream(stream) }

  func decode(_ data: Data, emit: (Data) throws -> Void) throws {
    guard !data.isEmpty else { return }
    try data.withUnsafeBytes { input in
      var source = ZSTD_inBuffer(src: input.baseAddress, size: input.count, pos: 0)
      while true {
        let previousInput = source.pos
        var output = [UInt8](repeating: 0, count: 65536)
        let (remaining, produced) = try output.withUnsafeMutableBytes { buffer in
          var destination = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
          let remaining = ZSTD_decompressStream(stream, &destination, &source)
          guard ZSTD_isError(remaining) == 0 else { throw ContentEncodingDecoder.DecodeError.decompressionFailed("zstd") }
          return (remaining, destination.pos)
        }
        if produced > 0 {
          try emit(Data(output.prefix(produced)))
        }
        isComplete = remaining == 0
        if source.pos == source.size, produced < output.count || remaining == 0 {
          return
        }
        if previousInput == source.pos, produced == 0 {
          return
        }
      }
    }
  }
}
