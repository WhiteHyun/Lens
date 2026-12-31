import Foundation

public struct WireFrame: Sendable, Equatable {
  public var header: Data
  public var payload: Data

  public init(header: Data, payload: Data = Data()) {
    self.header = header
    self.payload = payload
  }
}

public enum WireFraming: ChannelFraming {
  public struct Malformed: Error {
  }

  public static let maxFrameSize = 512 * 1024 * 1024

  public static func encode(_ frame: WireFrame) -> Data {
    var data = Data(capacity: 8 + frame.header.count + frame.payload.count)
    append(UInt32(4 + frame.header.count + frame.payload.count), to: &data)
    append(UInt32(frame.header.count), to: &data)
    data.append(frame.header)
    data.append(frame.payload)
    return data
  }

  public static func decode(_ buffer: inout Data) throws(Malformed) -> [WireFrame] {
    var frames = [WireFrame]()
    while buffer.count >= 4 {
      let start = buffer.startIndex
      let length = Int(readUInt32(buffer, at: start))
      guard length >= 4, length <= maxFrameSize else { throw Malformed() }
      guard buffer.count >= 4 + length else { break }
      let headerLength = Int(readUInt32(buffer, at: start + 4))
      guard headerLength <= length - 4 else { throw Malformed() }
      let headerStart = start + 8
      let payloadStart = headerStart + headerLength
      let end = start + 4 + length
      frames.append(WireFrame(
        header: Data(buffer[headerStart ..< payloadStart]),
        payload: Data(buffer[payloadStart ..< end]),
      ))
      buffer.removeSubrange(start ..< end)
    }
    return frames
  }

  private static func append(_ value: UInt32, to data: inout Data) {
    withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
  }

  private static func readUInt32(_ data: Data, at index: Data.Index) -> UInt32 {
    data[index ..< index + 4].reduce(0) { $0 << 8 | UInt32($1) }
  }
}

public typealias FrameChannel = MessageChannel<WireFraming>
