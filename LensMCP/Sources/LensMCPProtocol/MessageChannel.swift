import Foundation
import Synchronization

public protocol ChannelFraming: Sendable {
  associatedtype Message: Sendable

  static func encode(_ message: Message) -> Data
  static func decode(_ buffer: inout Data) throws -> [Message]
}

// swiftlint:disable:next no_unchecked_sendable
public final class MessageChannel<Framing: ChannelFraming>: @unchecked Sendable {
  private struct State {
    var closeRequested = false
    var readFinished = false
    var descriptorsClosed = false
  }

  public let messages: AsyncStream<Framing.Message>

  private let readFD: Int32
  private let writeFD: Int32
  private let readQueue: DispatchQueue = .init(label: "lens.mcp.channel.read")
  private let writeQueue: DispatchQueue = .init(label: "lens.mcp.channel.write")
  private let source: DispatchSourceRead
  private let continuation: AsyncStream<Framing.Message>.Continuation
  private let state: Mutex = .init(State())
  private var buffer: Data = .init()

  public init(readFD: Int32, writeFD: Int32) {
    self.readFD = readFD
    self.writeFD = writeFD
    (messages, continuation) = AsyncStream.makeStream(of: Framing.Message.self)
    source = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: readQueue)
    source.setEventHandler { [self] in readAvailable() }
    source.setCancelHandler { [self] in
      continuation.finish()
      state.withLock { $0.readFinished = true }
      closeDescriptorsIfDone()
    }
    source.resume()
  }

  public convenience init(socket fd: Int32) {
    self.init(readFD: fd, writeFD: fd)
  }

  public func send(_ message: Framing.Message) {
    let data = Framing.encode(message)
    writeQueue.async { [self] in
      guard !state.withLock({ $0.closeRequested }) else { return }
      data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        var offset = 0
        while offset < raw.count {
          let written = Darwin.write(writeFD, base + offset, raw.count - offset)
          if written > 0 {
            offset += written
          } else if written < 0, errno == EINTR {
            continue
          } else {
            return
          }
        }
      }
    }
  }

  public func flush(within limit: DispatchTimeInterval = .seconds(1)) {
    let written = DispatchSemaphore(value: 0)
    writeQueue.async { written.signal() }
    _ = written.wait(timeout: .now() + limit)
  }

  public func close() {
    writeQueue.async { [self] in
      state.withLock { $0.closeRequested = true }
      source.cancel()
      closeDescriptorsIfDone()
    }
  }

  private func closeDescriptorsIfDone() {
    let shouldClose = state.withLock { state in
      guard state.closeRequested, state.readFinished, !state.descriptorsClosed else { return false }
      state.descriptorsClosed = true
      return true
    }
    guard shouldClose else { return }
    Darwin.close(readFD)
    if writeFD != readFD {
      Darwin.close(writeFD)
    }
  }

  private func readAvailable() {
    var chunk = [UInt8](repeating: 0, count: 64 * 1024)
    let count = Darwin.read(readFD, &chunk, chunk.count)
    guard count > 0 else {
      if count < 0, errno == EINTR || errno == EAGAIN {
        return
      }
      source.cancel()
      return
    }
    buffer.append(contentsOf: chunk[0 ..< count])
    do {
      for message in try Framing.decode(&buffer) {
        continuation.yield(message)
      }
    } catch {
      source.cancel()
    }
  }
}
