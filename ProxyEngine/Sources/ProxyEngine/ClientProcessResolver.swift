import Darwin
import Foundation
import NIOCore
import Synchronization

public final class ClientProcessResolver: Sendable {
  public static let shared: ClientProcessResolver = .init()

  public enum Lookup: Equatable, Sendable {
    case found(TrafficClientApp)
    case notFound
    case deferred
  }

  private enum ProcessLookup {
    case found(pid_t)
    case notFound
    case deferred
  }

  private struct State {
    var recentPIDs: [pid_t] = []
    var lastMiss: ContinuousClock.Instant?
    var apps: [String: TrafficClientApp] = [:]
    var answersEveryLookup = false
    var simulators: [pid_t: RunningSimulator] = [:]
  }

  private struct RunningSimulator {
    let startTime: UInt64
    let simulator: TrafficSimulator
  }

  private static let recentLimit = 24
  private static let missInterval: Duration = .milliseconds(50)
  private static let appLimit = 256
  private static let ancestorLimit = 4

  private let state: Mutex<State> = .init(State())

  public init() {
  }

  public var answersEveryLookup: Bool {
    get { state.withLock { $0.answersEveryLookup } }
    set { state.withLock { $0.answersEveryLookup = newValue } }
  }

  public func lookUp(clientPort: Int, proxyPort: Int, proxyAddress: String? = nil) -> Lookup {
    let pid: pid_t
    let process = state.withLock {
      Self.process(clientPort: clientPort, proxyPort: proxyPort, proxyAddress: proxyAddress, state: &$0)
    }
    switch process {
    case let .found(found): pid = found
    case .notFound: return .notFound
    case .deferred: return .deferred
    }
    let simulator = simulator(of: pid)
    guard let executable = Self.appExecutable(of: pid, inSimulator: simulator != nil) else { return .notFound }
    var app = app(ofExecutable: executable)
    app.simulator = simulator
    return .found(app)
  }

  private func app(ofExecutable executable: String) -> TrafficClientApp {
    if let known = state.withLock({ $0.apps[executable] }) {
      return known
    }
    let app = TrafficClientApp.make(executable: executable)
    state.withLock { state in
      if state.apps.count >= Self.appLimit {
        state.apps.removeAll(keepingCapacity: true)
      }
      state.apps[executable] = app
    }
    return app
  }

  private func simulator(of pid: pid_t) -> TrafficSimulator? {
    var ancestor = pid
    for _ in 0 ..< Self.ancestorLimit {
      guard let parent = Self.processInfo(of: ancestor)?.parent, parent > 1 else { return nil }
      guard let info = Self.processInfo(of: parent) else { return nil }
      if info.name == "launchd_sim" {
        return simulator(launchedBy: parent, startTime: info.startTime)
      }
      ancestor = parent
    }
    return nil
  }

  private func simulator(launchedBy launchd: pid_t, startTime: UInt64) -> TrafficSimulator? {
    if let known = state.withLock({ $0.simulators[launchd] }), known.startTime == startTime {
      return known.simulator
    }
    guard let folder = TrafficSimulator.folder(inLaunchArguments: Self.arguments(of: launchd)) else { return nil }
    let simulator = TrafficSimulator(folder: folder)
    state.withLock { state in
      state.simulators = state.simulators.filter { $0.value.simulator.udid != simulator.udid }
      state.simulators[launchd] = RunningSimulator(startTime: startTime, simulator: simulator)
    }
    return simulator
  }

  public func app(clientPort: Int, proxyPort: Int, proxyAddress: String? = nil) -> TrafficClientApp? {
    if case let .found(app) = lookUp(clientPort: clientPort, proxyPort: proxyPort, proxyAddress: proxyAddress) {
      return app
    }
    return nil
  }

  public func pid(clientPort: Int, proxyPort: Int, proxyAddress: String? = nil) -> pid_t? {
    let process = state.withLock {
      Self.process(clientPort: clientPort, proxyPort: proxyPort, proxyAddress: proxyAddress, state: &$0)
    }
    if case let .found(pid) = process {
      return pid
    }
    return nil
  }

  private static func process(
    clientPort: Int,
    proxyPort: Int,
    proxyAddress: String?,
    state: inout State,
  ) -> ProcessLookup {
    guard
      let clientPort = UInt16(exactly: clientPort),
      let proxyPort = UInt16(exactly: proxyPort)
    else { return .notFound }
    let proxyAddress = proxyAddress.map(TrafficClientID.normalized)
    func holds(_ pid: pid_t) -> Bool {
      Self.holds(pid, from: clientPort, to: proxyPort, at: proxyAddress)
    }

    if let known = state.recentPIDs.first(where: holds) {
      remember(known, in: &state)
      return .found(known)
    }
    let now = ContinuousClock.now
    if !state.answersEveryLookup, let lastMiss = state.lastMiss, now - lastMiss < missInterval {
      return .deferred
    }
    let known = Set(state.recentPIDs)
    guard let found = allPIDs().first(where: { !known.contains($0) && holds($0) }) else {
      state.lastMiss = now
      return .notFound
    }
    remember(found, in: &state)
    return .found(found)
  }

  private static func remember(_ pid: pid_t, in state: inout State) {
    state.recentPIDs.removeAll { $0 == pid }
    state.recentPIDs.insert(pid, at: 0)
    if state.recentPIDs.count > recentLimit {
      state.recentPIDs.removeLast()
    }
  }

  private static func allPIDs() -> [pid_t] {
    let estimate = proc_listallpids(nil, 0)
    guard estimate > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
    let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    return count > 0 ? Array(pids.prefix(Int(count))) : []
  }

  private static func holds(
    _ pid: pid_t,
    from clientPort: UInt16,
    to proxyPort: UInt16,
    at proxyAddress: String?,
  ) -> Bool {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return false }
    var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
    let used = descriptors.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, size) }
    guard used > 0 else { return false }

    let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.size)
    for descriptor in descriptors.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride)
      where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
      var info = socket_fdinfo()
      guard
        proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize) == socketInfoSize,
        info.psi.soi_kind == Int32(SOCKINFO_TCP)
      else { continue }
      let socket = info.psi.soi_proto.pri_tcp.tcpsi_ini
      let local = UInt16(truncatingIfNeeded: socket.insi_lport).bigEndian
      let remote = UInt16(truncatingIfNeeded: socket.insi_fport).bigEndian
      if local == clientPort, remote == proxyPort, isConnected(socket, toThisMacAt: proxyAddress) {
        return true
      }
    }
    return false
  }

  private static func isConnected(_ socket: in_sockinfo, toThisMacAt proxyAddress: String?) -> Bool {
    let address = withUnsafeBytes(of: socket.insi_faddr) { Array($0) }
    guard address.count == 16 else { return false }
    let isIPv4 = Int32(socket.insi_vflag) & INI_IPV4 != 0
    guard let proxyAddress, !TrafficClientID.isLoopback(proxyAddress) else {
      return isLoopback(address, isIPv4: isIPv4)
    }
    if proxyAddress.hasPrefix("fe80:") {
      return !isIPv4 && address[0] == 0xFE && address[1] & 0xC0 == 0x80
    }
    return addressText(address, isIPv4: isIPv4) == proxyAddress
  }

  private static func isLoopback(_ address: [UInt8], isIPv4: Bool) -> Bool {
    if isIPv4 {
      return address[12] == 127
    }
    let isLoopback6 = address.dropLast().allSatisfy { $0 == 0 } && address[15] == 1
    let isMappedLoopback4 = address.prefix(10).allSatisfy { $0 == 0 }
      && address[10] == 0xFF && address[11] == 0xFF && address[12] == 127
    return isLoopback6 || isMappedLoopback4
  }

  static func addressText(_ address: [UInt8], isIPv4: Bool) -> String? {
    guard address.count == 16 else { return nil }
    var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    let written = address.withUnsafeBytes { bytes in
      isIPv4
        ? inet_ntop(AF_INET, bytes.baseAddress.map { $0 + 12 }, &text, socklen_t(text.count))
        : inet_ntop(AF_INET6, bytes.baseAddress, &text, socklen_t(text.count))
    }
    guard written != nil else { return nil }
    return TrafficClientID.normalized(String(cString: text))
  }

  private struct ProcessInfo {
    let parent: pid_t
    let name: String
    let startTime: UInt64
  }

  private static func processInfo(of pid: pid_t) -> ProcessInfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    let name = withUnsafeBytes(of: info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    return ProcessInfo(parent: pid_t(bitPattern: info.pbi_ppid), name: name, startTime: info.pbi_start_tvsec)
  }

  private static func arguments(of pid: pid_t) -> [String] {
    var name = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0 else { return [] }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, UInt32(name.count), &bytes, &size, nil, 0) == 0 else { return [] }
    return arguments(in: bytes.prefix(size))
  }

  static func arguments(in bytes: some Collection<UInt8>) -> [String] {
    let countSize = MemoryLayout<Int32>.size
    guard bytes.count > countSize else { return [] }
    let count = bytes.prefix(countSize).reversed().reduce(0) { $0 << 8 | Int($1) }
    var rest = bytes.dropFirst(countSize).drop { $0 != 0 }.drop { $0 == 0 }
    var arguments = [String]()
    while arguments.count < count, !rest.isEmpty {
      arguments.append(String(decoding: rest.prefix { $0 != 0 }, as: UTF8.self))
      rest = rest.drop { $0 != 0 }.dropFirst()
    }
    return arguments
  }

  private static func executablePath(of pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return String(cString: buffer)
  }

  // macOS: holds the simulator responsible for every process in it.
  private static func appExecutable(of pid: pid_t, inSimulator: Bool) -> String? {
    guard let executable = executablePath(of: pid) else { return nil }
    guard
      !inSimulator,
      TrafficClientApp.isSharedService(executable: executable),
      let owner = responsiblePID(for: pid), owner != pid,
      let ownerExecutable = executablePath(of: owner),
      TrafficClientApp.bundlePath(ofExecutable: ownerExecutable) != nil
    else { return executable }
    return ownerExecutable
  }

  private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t

  // macOS: declares this function in no header.
  private static let responsiblePIDFunction: ResponsiblePID? = dlsym(
    UnsafeMutableRawPointer(bitPattern: -2),
    "responsibility_get_pid_responsible_for_pid",
  )
  .map { unsafeBitCast($0, to: ResponsiblePID.self) }

  private static func responsiblePID(for pid: pid_t) -> pid_t? {
    guard let function = responsiblePIDFunction else { return nil }
    let owner = function(pid)
    return owner > 0 ? owner : nil
  }
}

extension ClientProcessResolver {
  func lookUp(for channel: any Channel) -> Lookup {
    guard
      let client = channel.remoteAddress,
      let proxy = channel.localAddress,
      TrafficClientID.isOnThisMac(client: client.ipAddress, proxy: proxy.ipAddress),
      let clientPort = client.port,
      let proxyPort = proxy.port
    else { return .notFound }
    return lookUp(clientPort: clientPort, proxyPort: proxyPort, proxyAddress: proxy.ipAddress)
  }

  func app(for channel: any Channel) -> TrafficClientApp? {
    if case let .found(app) = lookUp(for: channel) {
      return app
    }
    return nil
  }

  static func recordedClientAddress(of channel: any Channel) -> String? {
    TrafficClientID.recordedAddress(
      client: channel.remoteAddress?.ipAddress,
      proxy: channel.localAddress?.ipAddress,
    )
  }
}
