import Darwin
import Foundation
import NIOCore
import Synchronization

public struct ProxyDevice: Codable, Hashable, Sendable, Identifiable {
  public let address: String
  public let platform: ClientPlatform?

  public init(address: String, platform: ClientPlatform? = nil) {
    self.address = address
    self.platform = platform
  }

  public var id: String {
    address
  }
}

public final class ClientAccess: Sendable {
  private struct State {
    var allowedHardware: Set<String>
    var allowedAddresses: Set<String> = []
    var denied: Set<String> = []
    var waiting: [Waiting] = []
    var onChange: (@Sendable () -> Void)?
  }

  private struct Waiting {
    let device: ProxyDevice
    let hardware: String?
  }

  static let waitingLimit = 8

  private let state: Mutex<State>
  private let hardwareAddress: @Sendable (String) -> String?
  private let isOnThisMac: @Sendable (_ client: String?, _ proxy: String?) -> Bool

  public convenience init(allowedHardware: Set<String> = []) {
    self.init(
      allowedHardware: allowedHardware,
      hardwareAddress: NeighborTable.hardwareAddress(of:),
      isOnThisMac: TrafficClientID.isOnThisMac(client:proxy:),
    )
  }

  init(
    allowedHardware: Set<String> = [],
    hardwareAddress: @escaping @Sendable (String) -> String?,
    isOnThisMac: @escaping @Sendable (_ client: String?, _ proxy: String?) -> Bool = TrafficClientID
      .isOnThisMac(client:proxy:),
  ) {
    state = Mutex(State(allowedHardware: allowedHardware))
    self.hardwareAddress = hardwareAddress
    self.isOnThisMac = isOnThisMac
  }

  public var waiting: [ProxyDevice] {
    state.withLock { $0.waiting.map(\.device) }
  }

  public var allowedHardware: Set<String> {
    state.withLock { $0.allowedHardware }
  }

  public var allowedCount: Int {
    state.withLock { $0.allowedHardware.count + $0.allowedAddresses.count }
  }

  public func observe(_ onChange: @escaping @Sendable () -> Void) {
    state.withLock { $0.onChange = onChange }
  }

  public func restore(allowedHardware: Set<String>) {
    change { state in
      state.allowedHardware = allowedHardware
      state.waiting.removeAll { $0.hardware.map(allowedHardware.contains) ?? false }
    }
  }

  public func answer(_ address: String, allows: Bool) {
    change { state in
      guard let index = state.waiting.firstIndex(where: { $0.device.address == address }) else { return }
      let hardware = state.waiting.remove(at: index).hardware
      if allows {
        if let hardware {
          state.allowedHardware.insert(hardware)
        } else {
          state.allowedAddresses.insert(address)
        }
      } else {
        state.denied.insert(address)
      }
    }
  }

  public func forgetAll() {
    change { state in
      state.allowedHardware = []
      state.allowedAddresses = []
      state.denied = []
    }
  }

  public func endRun() {
    change { state in
      state.allowedAddresses = []
      state.denied = []
      state.waiting = []
    }
  }

  func isOtherDevice(_ channel: any Channel) -> Bool {
    !isOnThisMac(channel.remoteAddress?.ipAddress, channel.localAddress?.ipAddress)
  }

  func admits(_ channel: any Channel, headers: [(String, String)]) -> Bool {
    guard isOtherDevice(channel) else { return true }
    guard let address = channel.remoteAddress?.ipAddress else { return false }
    return admits(address: TrafficClientID.normalized(address), headers: headers)
  }

  func hasDenied(_ channel: any Channel) -> Bool {
    guard let address = channel.remoteAddress?.ipAddress else { return false }
    return state.withLock { $0.denied.contains(TrafficClientID.normalized(address)) }
  }

  func admits(address: String, headers: [(String, String)]) -> Bool {
    let hardware = hardwareAddress(address)
    let platform = ClientPlatform.detect(headers: headers)
    let (isAdmitted, onChange) = state.withLock { state -> (Bool, (@Sendable () -> Void)?) in
      if hardware.map(state.allowedHardware.contains) ?? state.allowedAddresses.contains(address) {
        return (true, nil)
      }
      guard
        !state.denied.contains(address),
        !state.waiting.contains(where: { $0.device.address == address }),
        state.waiting.count < Self.waitingLimit
      else { return (false, nil) }
      state.waiting.append(Waiting(device: ProxyDevice(address: address, platform: platform), hardware: hardware))
      return (false, state.onChange)
    }
    onChange?()
    return isAdmitted
  }

  private func change(_ body: (inout State) -> Void) {
    let onChange = state.withLock { state in
      body(&state)
      return state.onChange
    }
    onChange?()
  }
}

enum NeighborTable {
  static func hardwareAddress(of address: String) -> String? {
    var wanted = in_addr()
    guard inet_pton(AF_INET, address, &wanted) == 1 else { return nil }
    guard let table = routes() else { return nil }
    return hardwareAddress(of: wanted.s_addr, in: table)
  }

  private static func routes() -> [UInt8]? {
    var name = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO]
    var size = 0
    guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0 else { return nil }
    var table = [UInt8](repeating: 0, count: size + 4096)
    size = table.count
    guard sysctl(&name, UInt32(name.count), &table, &size, nil, 0) == 0 else { return nil }
    return Array(table.prefix(size))
  }

  static func hardwareAddress(of wanted: in_addr_t, in table: [UInt8]) -> String? {
    let entries = entries(in: table)
    guard
      let hardware = entries.first(where: { $0.address == wanted })?.hardware,
      !entries.contains(where: { $0.address != wanted && $0.hardware == hardware })
    else { return nil }
    return hardware.map { String(format: "%02x", $0) }.joined(separator: ":")
  }

  private static func entries(in table: [UInt8]) -> [(address: in_addr_t, hardware: [UInt8])] {
    table.withUnsafeBytes { bytes in
      var entries = [(address: in_addr_t, hardware: [UInt8])]()
      let headerSize = MemoryLayout<rt_msghdr>.size
      var offset = 0
      while offset + headerSize <= bytes.count {
        let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self).rtm_msglen)
        guard length > headerSize, offset + length <= bytes.count else { break }
        let message = UnsafeRawBufferPointer(rebasing: bytes[offset ..< offset + length])
        offset += length

        guard headerSize + MemoryLayout<sockaddr_in>.size <= length else { continue }
        let device = message.loadUnaligned(fromByteOffset: headerSize, as: sockaddr_in.self)
        let link = headerSize + max(4, (Int(device.sin_len) + 3) & ~3)
        guard link + 8 <= length, message[link + 1] == UInt8(AF_LINK) else { continue }
        let start = link + 8 + Int(message[link + 5])
        let count = Int(message[link + 6])
        guard count == 6, start + count <= length else { continue }
        entries.append((device.sin_addr.s_addr, Array(message[start ..< start + count])))
      }
      return entries
    }
  }
}
