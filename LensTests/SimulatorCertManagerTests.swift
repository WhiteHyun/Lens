import Foundation
import Testing
@testable import Lens

@MainActor
struct SimulatorCertManagerStateTests {
  @Test
  func `initial status is unknown`() {
    let manager = SimulatorCertManager()
    #expect(manager.installStatus == .unknown)
    #expect(manager.bootedDevices.isEmpty)
    #expect(!manager.isXcodeAvailable)
    #expect(!manager.hasLookedForXcode)
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `certificate identity and newly booted devices invalidate trust readiness`() async {
    let runner = SimulatorCommandRunner()
    await runner.setDevices([("A", "iPhone A")])
    let manager = SimulatorCertManager(commandRunner: { await runner.run($0) })

    await manager.checkXcodeAvailability()
    await manager.refreshBootedDevices()
    await manager.installCertificate(pemData: "certificate-a", certificateIdentity: "fingerprint-a")
    #expect(manager.installStatus == .installed)

    await runner.setDevices([])
    await manager.refreshBootedDevices()
    manager.setActiveCertificateIdentity("fingerprint-b")
    await runner.setDevices([("A", "iPhone A")])
    await manager.refreshBootedDevices()
    #expect(manager.installStatus == .notInstalled)

    await manager.installCertificate(pemData: "certificate-b", certificateIdentity: "fingerprint-b")
    await runner.setDevices([("A", "iPhone A"), ("B", "iPhone B")])
    await manager.refreshBootedDevices()
    #expect(manager.installStatus == .notInstalled)
  }

  @Test
  func `command line tools without simctl are not treated as Xcode`() async {
    let manager = SimulatorCertManager(commandRunner: { arguments in
      #expect(arguments == ["--find", "simctl"])
      return (1, "", "unable to find utility simctl")
    })

    await manager.checkXcodeAvailability()
    #expect(!manager.isXcodeAvailable)
    #expect(manager.hasLookedForXcode)
    #expect(manager.installStatus == .unknown)
  }

  @Test
  func `in flight install cannot overwrite certificate and device changes`() async {
    let runner = SuspendedSimulatorInstallRunner()
    await runner.setDevices([("A", "iPhone A")])
    let manager = SimulatorCertManager(commandRunner: { await runner.run($0) })
    await manager.checkXcodeAvailability()
    await manager.refreshBootedDevices()

    let installation = Task {
      await manager.installCertificate(pemData: "certificate-a", certificateIdentity: "fingerprint-a")
    }
    await runner.waitUntilInstallStarts()

    manager.setActiveCertificateIdentity("fingerprint-b")
    await runner.setDevices([("A", "iPhone A"), ("B", "iPhone B")])
    await manager.refreshBootedDevices()
    await runner.finishInstall()
    await installation.value

    #expect(manager.installStatus == .notInstalled)
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `device discovery does not discard a compatible in flight install`() async {
    let runner = SuspendedSimulatorInstallRunner()
    await runner.setDevices([("A", "iPhone A")])
    let manager = SimulatorCertManager(commandRunner: { await runner.run($0) })
    await manager.checkXcodeAvailability()
    await manager.refreshBootedDevices()

    let installation = Task {
      await manager.installCertificate(pemData: "certificate-a", certificateIdentity: "fingerprint-a")
    }
    await runner.waitUntilInstallStarts()
    await manager.checkXcodeAvailability()
    await manager.refreshBootedDevices()
    await runner.finishInstall()
    await installation.value

    #expect(manager.installStatus == .installed)
  }

  @Test
  func `newest device discovery wins when refreshes finish out of order`() async {
    let runner = OutOfOrderSimulatorRefreshRunner()
    let manager = SimulatorCertManager(commandRunner: { await runner.run($0) })
    await manager.checkXcodeAvailability()

    let olderRefresh = Task { await manager.refreshBootedDevices() }
    await runner.waitUntilOlderRefreshStarts()
    await manager.refreshBootedDevices()
    await runner.finishOlderRefresh()
    await olderRefresh.value

    #expect(manager.bootedDevices.map(\.udid) == ["A", "B"])
    #expect(manager.installStatus == .notInstalled)
  }
}

private actor OutOfOrderSimulatorRefreshRunner {
  private var listCalls = 0
  private var olderStarted = false
  private var startWaiters: [CheckedContinuation<Void, Never>] = []
  private var olderContinuation: CheckedContinuation<SimulatorCertManager.CommandResult, Never>?

  func run(_ arguments: [String]) async -> SimulatorCertManager.CommandResult {
    if arguments == ["--find", "simctl"] {
      return (0, "simctl", "")
    }
    guard arguments.prefix(3) == ["simctl", "list", "devices"] else { return (0, "", "") }
    listCalls += 1
    if listCalls == 1 {
      olderStarted = true
      for startWaiter in startWaiters {
        startWaiter.resume()
      }
      startWaiters.removeAll()
      return await withCheckedContinuation { olderContinuation = $0 }
    }
    return Self.devicesJSON([("A", "iPhone A"), ("B", "iPhone B")])
  }

  func waitUntilOlderRefreshStarts() async {
    guard !olderStarted else { return }
    await withCheckedContinuation { startWaiters.append($0) }
  }

  func finishOlderRefresh() {
    olderContinuation?.resume(returning: Self.devicesJSON([("A", "iPhone A")]))
    olderContinuation = nil
  }

  private static func devicesJSON(_ devices: [(String, String)]) -> SimulatorCertManager.CommandResult {
    let entries = devices.map {
      "{\"udid\":\"\($0.0)\",\"name\":\"\($0.1)\",\"state\":\"Booted\",\"isAvailable\":true}"
    }.joined(separator: ",")
    return (0, "{\"devices\":{\"com.apple.CoreSimulator.SimRuntime.iOS-26-0\":[\(entries)]}}", "")
  }
}

private actor SimulatorCommandRunner {
  private var devices: [(udid: String, name: String)] = []

  func setDevices(_ devices: [(String, String)]) {
    self.devices = devices.map { (udid: $0.0, name: $0.1) }
  }

  func run(_ arguments: [String]) -> SimulatorCertManager.CommandResult {
    if arguments == ["--find", "simctl"] {
      return (0, "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl", "")
    }
    if arguments.prefix(3) == ["simctl", "list", "devices"] {
      let entries = devices.map {
        "{\"udid\":\"\($0.udid)\",\"name\":\"\($0.name)\",\"state\":\"Booted\",\"isAvailable\":true}"
      }.joined(separator: ",")
      return (0, "{\"devices\":{\"com.apple.CoreSimulator.SimRuntime.iOS-26-0\":[\(entries)]}}", "")
    }
    return (0, "", "")
  }
}

private actor SuspendedSimulatorInstallRunner {
  private var devices: [(udid: String, name: String)] = []
  private var installStarted = false
  private var installStartWaiters: [CheckedContinuation<Void, Never>] = []
  private var installContinuations: [CheckedContinuation<SimulatorCertManager.CommandResult, Never>] = []

  func setDevices(_ devices: [(String, String)]) {
    self.devices = devices.map { (udid: $0.0, name: $0.1) }
  }

  func run(_ arguments: [String]) async -> SimulatorCertManager.CommandResult {
    if arguments == ["--find", "simctl"] {
      return (0, "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl", "")
    }
    if arguments.prefix(3) == ["simctl", "list", "devices"] {
      let entries = devices.map {
        "{\"udid\":\"\($0.udid)\",\"name\":\"\($0.name)\",\"state\":\"Booted\",\"isAvailable\":true}"
      }.joined(separator: ",")
      return (0, "{\"devices\":{\"com.apple.CoreSimulator.SimRuntime.iOS-26-0\":[\(entries)]}}", "")
    }
    if arguments.prefix(2) == ["simctl", "keychain"] {
      installStarted = true
      let waiters = installStartWaiters
      installStartWaiters.removeAll()
      for waiter in waiters {
        waiter.resume()
      }
      return await withCheckedContinuation { continuation in
        installContinuations.append(continuation)
      }
    }
    return (0, "", "")
  }

  func waitUntilInstallStarts() async {
    guard !installStarted else { return }
    await withCheckedContinuation { continuation in
      installStartWaiters.append(continuation)
    }
  }

  func finishInstall() {
    let continuations = installContinuations
    installContinuations.removeAll()
    for continuation in continuations {
      continuation.resume(returning: (0, "", ""))
    }
  }
}

@MainActor
struct ParseDevicesJSONTests {
  @Test
  func `parses booted devices`() {
    let json = """
      {
        "devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "ABC-123", "name": "iPhone 16", "state": "Booted", "isAvailable": true},
            {"udid": "DEF-456", "name": "iPhone 16 Pro", "state": "Booted", "isAvailable": true}
          ]
        }
      }
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices.count == 2)
    #expect(devices[0].name == "iPhone 16")
    #expect(devices[0].udid == "ABC-123")
    #expect(devices[0].runtime == "iOS 18.0")
    #expect(devices[1].name == "iPhone 16 Pro")
  }

  @Test
  func `filters non-booted devices`() {
    let json = """
      {
        "devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "A", "name": "iPhone A", "state": "Booted", "isAvailable": true},
            {"udid": "B", "name": "iPhone B", "state": "Shutdown", "isAvailable": true}
          ]
        }
      }
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices.count == 1)
    #expect(devices[0].udid == "A")
  }

  @Test
  func `filters unavailable devices`() {
    let json = """
      {
        "devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "A", "name": "iPhone A", "state": "Booted", "isAvailable": true},
            {"udid": "B", "name": "iPhone B", "state": "Booted", "isAvailable": false}
          ]
        }
      }
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices.count == 1)
    #expect(devices[0].udid == "A")
  }

  @Test
  func `returns empty for empty devices`() {
    let json = """
      {"devices": {}}
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices.isEmpty)
  }

  @Test
  func `returns empty for malformed JSON`() {
    let devices = SimulatorCertManager.parseDevicesJSON(Data("not json".utf8))
    #expect(devices.isEmpty)
  }

  @Test
  func `parses multiple runtimes`() {
    let json = """
      {
        "devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "A", "name": "iPhone 16", "state": "Booted", "isAvailable": true}
          ],
          "com.apple.CoreSimulator.SimRuntime.watchOS-11-0": [
            {"udid": "B", "name": "Apple Watch", "state": "Booted", "isAvailable": true}
          ]
        }
      }
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices.count == 2)
    let runtimes = Set(devices.map(\.runtime))
    #expect(runtimes.contains("iOS 18.0"))
    #expect(runtimes.contains("watchOS 11.0"))
  }

  @Test
  func `sorts devices by name`() {
    let json = """
      {
        "devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "B", "name": "iPad Pro", "state": "Booted", "isAvailable": true},
            {"udid": "A", "name": "iPhone 16", "state": "Booted", "isAvailable": true}
          ]
        }
      }
      """
    let devices = SimulatorCertManager.parseDevicesJSON(Data(json.utf8))
    #expect(devices[0].name == "iPad Pro")
    #expect(devices[1].name == "iPhone 16")
  }
}

@MainActor
struct RuntimeDisplayNameTests {
  @Test
  func `converts iOS runtime`() {
    let name = SimulatorCertManager.runtimeDisplayName(
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0"
    )
    #expect(name == "iOS 18.0")
  }

  @Test
  func `converts watchOS runtime`() {
    let name = SimulatorCertManager.runtimeDisplayName(
      "com.apple.CoreSimulator.SimRuntime.watchOS-11-0"
    )
    #expect(name == "watchOS 11.0")
  }

  @Test
  func `converts tvOS runtime`() {
    let name = SimulatorCertManager.runtimeDisplayName(
      "com.apple.CoreSimulator.SimRuntime.tvOS-18-0"
    )
    #expect(name == "tvOS 18.0")
  }

  @Test
  func `converts three-part version`() {
    let name = SimulatorCertManager.runtimeDisplayName(
      "com.apple.CoreSimulator.SimRuntime.iOS-17-5-1"
    )
    #expect(name == "iOS 17.5.1")
  }

  @Test
  func `returns input for unknown format`() {
    let name = SimulatorCertManager.runtimeDisplayName("some-unknown-format")
    #expect(name == "some-unknown-format")
  }

  @Test
  func `handles prefix only`() {
    let name = SimulatorCertManager.runtimeDisplayName(
      "com.apple.CoreSimulator.SimRuntime.visionOS-2-0"
    )
    #expect(name == "visionOS 2.0")
  }
}
