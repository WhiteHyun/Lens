import Foundation
import Testing
@testable import LensMCPProtocol

struct MessageChannelTests {
  @Test
  func `flush waits until what was queued is written`() throws {
    let (end, peer) = try sockets()
    let channel = FrameChannel(socket: end)
    defer { channel.close() }
    defer { close(peer) }
    let frame = WireFrame(header: Data(repeating: 0x20, count: 200))
    for _ in 0 ..< 20 {
      channel.send(frame)
    }

    channel.flush()

    var bytes = [UInt8](repeating: 0, count: 64 * 1024)
    let count = recv(peer, &bytes, bytes.count, MSG_DONTWAIT)
    #expect(count == WireFraming.encode(frame).count * 20)
  }

  @Test
  func `a peer that reads nothing holds it up for a moment only`() throws {
    let (end, peer) = try sockets()
    let channel = FrameChannel(socket: end)
    channel.send(WireFrame(header: Data(repeating: 0x20, count: 4 * 1024 * 1024)))
    let start = ContinuousClock.now

    channel.flush(within: .milliseconds(100))

    #expect(ContinuousClock.now - start >= .milliseconds(100))
    close(peer)
    channel.close()
  }

  private func sockets() throws -> (end: Int32, peer: Int32) {
    var pair: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    var on: Int32 = 1
    setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    return (pair[0], pair[1])
  }
}
