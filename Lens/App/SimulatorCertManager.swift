import Foundation
import os.log

@Observable
@MainActor
final class SimulatorCertManager {
  typealias CommandResult = (exitCode: Int32, stdout: String, stderr: String)
  typealias CommandRunner = @Sendable ([String]) async -> CommandResult

  enum InstallStatus: Equatable {
    case unknown
    case noBootedDevice
    case notInstalled
    case installed
    case error(String)
  }

  struct SimulatorDevice: Equatable, Identifiable {
    let udid: String
    let name: String
    let runtime: String
    var id: String {
      udid
    }
  }

  private(set) var installStatus: InstallStatus = .unknown
  private(set) var bootedDevices: [SimulatorDevice] = []
  private(set) var isXcodeAvailable = false
  private(set) var hasLookedForXcode = false
  private(set) var isOperationInProgress = false
  private var installedDeviceIDs: Set<String> = []
  private var activeCertificateIdentity: String?
  private var availabilityGeneration: UInt = 0
  private var discoveryGeneration: UInt = 0
  @ObservationIgnored private let commandRunner: CommandRunner

  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "SimulatorCertManager",
  )

  init(commandRunner: @escaping CommandRunner = { await SimulatorCertManager.runXcrun(arguments: $0) }) {
    self.commandRunner = commandRunner
  }

  func checkXcodeAvailability() async {
    availabilityGeneration &+= 1
    let generation = availabilityGeneration
    let available = await commandRunner(["--find", "simctl"])
    guard availabilityGeneration == generation else { return }
    isXcodeAvailable = available.exitCode == 0
    hasLookedForXcode = true

    // swiftformat:disable redundantSelf
    Self.logger.info(
      "Xcode availability check: exitCode=\(available.exitCode), available=\(self.isXcodeAvailable), stdout=\(available.stdout, privacy: .public), stderr=\(available.stderr, privacy: .public)"
    )
    // swiftformat:enable redundantSelf
    if !isXcodeAvailable {
      discoveryGeneration &+= 1
      bootedDevices = []
      installedDeviceIDs.removeAll()
      installStatus = .unknown
    }
  }

  func refreshBootedDevices() async {
    discoveryGeneration &+= 1
    let generation = discoveryGeneration
    guard isXcodeAvailable else {
      bootedDevices = []
      installStatus = .unknown
      return
    }

    let result = await commandRunner(["simctl", "list", "devices", "booted", "--json"])
    guard discoveryGeneration == generation else {
      Self.logger.info("Discarded stale Simulator device discovery result")
      return
    }
    guard result.exitCode == 0 else {
      bootedDevices = []
      installStatus = .error(String(localized: "Failed to list simulators: \(result.stderr)"))
      return
    }

    let devices = Self.parseDevicesJSON(Data(result.stdout.utf8))
    bootedDevices = devices

    if devices.isEmpty {
      installStatus = .noBootedDevice
    } else {
      let bootedIDs = Set(devices.map(\.udid))
      installStatus = installedDeviceIDs.isSuperset(of: bootedIDs) ? .installed : .notInstalled
    }
  }

  func setActiveCertificateIdentity(_ identity: String?) {
    guard activeCertificateIdentity != identity else { return }
    activeCertificateIdentity = identity
    installedDeviceIDs.removeAll()
    if !bootedDevices.isEmpty {
      installStatus = .notInstalled
    }
  }

  func installCertificate(pemData: String, certificateIdentity: String) async {
    guard !isOperationInProgress else { return }
    setActiveCertificateIdentity(certificateIdentity)
    isOperationInProgress = true
    let devices = bootedDevices
    let bootedIDs = Set(devices.map(\.udid))
    defer {
      isOperationInProgress = false
      if activeCertificateIdentity == certificateIdentity, Set(bootedDevices.map(\.udid)) == bootedIDs {
        AppTelemetry.track(.certificate(simulator: true, installed: installStatus == .installed))
      }
    }

    guard !bootedDevices.isEmpty else {
      installStatus = .noBootedDevice
      return
    }

    installedDeviceIDs.subtract(bootedIDs)

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("lens_ca_\(UUID().uuidString).pem")
    do {
      try pemData.write(to: tempURL, atomically: true, encoding: .utf8)
    } catch {
      installStatus = .error(String(localized: "Failed to write temporary certificate: \(error.localizedDescription)"))
      return
    }
    defer { try? FileManager.default.removeItem(at: tempURL) }

    var failures = [String]()
    var installedIDs = Set<String>()
    for device in devices {
      let result = await commandRunner(["simctl", "keychain", device.udid, "add-root-cert", tempURL.path])
      if result.exitCode != 0 {
        let exitCode = String(result.exitCode)
        let logged = result.stderr.isEmpty ? "exit code \(exitCode)" : result.stderr
        let shown = result.stderr.isEmpty ? String(localized: "exit code \(exitCode)") : result.stderr
        failures.append("\(device.name): \(shown)")
        Self.logger.warning(
          "Failed to install cert on \(device.name, privacy: .public): \(logged, privacy: .public)"
        )
      } else {
        installedIDs.insert(device.udid)
        Self.logger.info("Installed CA cert on simulator: \(device.name, privacy: .public)")
      }
    }

    guard
      activeCertificateIdentity == certificateIdentity,
      Set(bootedDevices.map(\.udid)) == bootedIDs
    else {
      Self.logger.info("Discarded stale Simulator certificate installation result")
      return
    }
    installedDeviceIDs.formUnion(installedIDs)

    if failures.isEmpty {
      installStatus = .installed
    } else {
      let summary = failures.joined(separator: "; ")
      installStatus = .error(String(localized: "Certificate installation failed: \(summary)"))
      Self.logger.warning("Simulator certificate failures: \(summary, privacy: .public)")
    }
  }

  nonisolated static func parseDevicesJSON(_ data: Data) -> [SimulatorDevice] {
    struct SimctlOutput: Decodable {
      let devices: [String: [DeviceEntry]]
    }
    struct DeviceEntry: Decodable {
      let udid: String
      let name: String
      let state: String
      let isAvailable: Bool
    }

    guard let output = try? JSONDecoder().decode(SimctlOutput.self, from: data) else {
      return []
    }

    var result = [SimulatorDevice]()
    for (runtimeID, entries) in output.devices {
      for entry in entries where entry.state == "Booted" && entry.isAvailable {
        result.append(SimulatorDevice(
          udid: entry.udid,
          name: entry.name,
          runtime: runtimeDisplayName(runtimeID),
        ))
      }
    }

    return result.sorted { $0.name < $1.name }
  }

  nonisolated static func runtimeDisplayName(_ runtimeID: String) -> String {
    let prefix = "com.apple.CoreSimulator.SimRuntime."
    guard runtimeID.hasPrefix(prefix) else { return runtimeID }

    let suffix = String(runtimeID.dropFirst(prefix.count))
    guard let firstDash = suffix.firstIndex(of: "-") else { return suffix }

    let platform = String(suffix[suffix.startIndex ..< firstDash])
    let versionPart = String(suffix[suffix.index(after: firstDash)...])
    let version = versionPart.replacingOccurrences(of: "-", with: ".")

    return "\(platform) \(version)"
  }

  private static func runXcrun(
    arguments: [String]
  ) async -> (exitCode: Int32, stdout: String, stderr: String) {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
          try process.run()
        } catch {
          continuation.resume(returning: (1, "", error.localizedDescription))
          return
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: stdoutData, encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        continuation.resume(returning: (process.terminationStatus, stdout, stderr))
      }
    }
  }
}
