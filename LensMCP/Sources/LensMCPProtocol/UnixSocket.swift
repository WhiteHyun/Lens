import Foundation

public enum UnixSocket {
  public struct Failure: Error, CustomStringConvertible {
    public let operation: String
    public let code: Int32

    public var description: String {
      "\(operation) failed: \(String(cString: strerror(code)))"
    }
  }

  public static func listen(path: String) throws(Failure) -> Int32 {
    unlink(path)
    let fd = try makeSocket()
    do throws(Failure) {
      try withAddress(path) { address, length throws(Failure) in
        guard bind(fd, address, length) == 0 else { throw Failure(operation: "bind", code: errno) }
      }
      guard chmod(path, 0o600) == 0 else { throw Failure(operation: "chmod", code: errno) }
      guard Darwin.listen(fd, 16) == 0 else { throw Failure(operation: "listen", code: errno) }
      _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
      return fd
    } catch {
      close(fd)
      throw error
    }
  }

  public static func connect(path: String) throws(Failure) -> Int32 {
    let fd = try makeSocket()
    do throws(Failure) {
      try withAddress(path) { address, length throws(Failure) in
        guard Darwin.connect(fd, address, length) == 0 else { throw Failure(operation: "connect", code: errno) }
      }
      return fd
    } catch {
      close(fd)
      throw error
    }
  }

  public static func accept(_ listener: Int32) -> Int32? {
    let fd = Darwin.accept(listener, nil, nil)
    guard fd >= 0 else { return nil }
    _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
    disableSigPipe(fd)
    return fd
  }

  private static func makeSocket() throws(Failure) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Failure(operation: "socket", code: errno) }
    disableSigPipe(fd)
    return fd
  }

  private static func disableSigPipe(_ fd: Int32) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
  }

  private static func withAddress(
    _ path: String,
    _ body: (UnsafePointer<sockaddr>, socklen_t) throws(Failure) -> Void,
  ) throws(Failure) {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard bytes.count < capacity else { throw Failure(operation: "socket path (\(bytes.count) bytes)", code: ENAMETOOLONG) }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
      raw.copyBytes(from: bytes)
      raw[bytes.count] = 0
    }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    try withUnsafePointer(to: &address) { pointer throws(Failure) in
      try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address throws(Failure) in
        try body(address, length)
      }
    }
  }
}
