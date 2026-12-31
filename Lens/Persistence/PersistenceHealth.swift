import AppKit
import LensDatabase
import Observation
import SQLiteData

nonisolated enum PersistenceMode: Equatable, Sendable {
  case persistent
  case safeMode(reason: String)
  case relaunchRequired(error: String? = nil)

  var requiresAttention: Bool {
    self != .persistent
  }

  var title: String {
    switch self {
    case .persistent:
      String(localized: "Storage Ready")
    case .safeMode:
      String(localized: "Storage Safe Mode")
    case .relaunchRequired:
      String(localized: "Storage Restored")
    }
  }

  var message: String {
    switch self {
    case .persistent:
      return String(localized: "Lens is saving changes to its persistent database.")
    case .safeMode:
      return String(localized: "Changes and sessions are temporary and will be lost when Lens quits.")
    case let .relaunchRequired(error):
      if error == nil {
        return String(localized: "Persistent storage is available again. Relaunch Lens to leave Safe Mode.")
      }
      return String(
        localized: "Persistent storage is available, but Lens could not relaunch. Close and reopen Lens manually."
      )
    }
  }

  var actionTitle: String? {
    switch self {
    case .persistent:
      nil
    case .safeMode:
      String(localized: "Retry Storage")
    case .relaunchRequired:
      String(localized: "Relaunch Lens")
    }
  }
}

nonisolated struct PersistenceBootstrapResult {
  let database: any DatabaseWriter
  let mode: PersistenceMode
}

nonisolated struct PersistenceRelaunchError: LocalizedError {
  let status: Int32
  let details: String

  var errorDescription: String? {
    let suffix = details.isEmpty ? "" : " \(details)"
    return String(localized: "Lens could not launch a replacement process (status \(String(status))).") + suffix
  }
}

nonisolated enum PersistenceBootstrap {
  static func start(
    persistentStore: () throws -> any DatabaseWriter,
    temporaryStore: () throws -> any DatabaseWriter,
  ) throws -> PersistenceBootstrapResult {
    do {
      return try PersistenceBootstrapResult(database: persistentStore(), mode: .persistent)
    } catch {
      return try PersistenceBootstrapResult(
        database: temporaryStore(),
        mode: .safeMode(reason: error.localizedDescription),
      )
    }
  }
}

@Observable
@MainActor
final class PersistenceHealth {
  private(set) var mode: PersistenceMode

  @ObservationIgnored private let retryPersistentStore: () throws -> Void
  @ObservationIgnored private let relaunch: @MainActor () throws -> Void

  init(
    mode: PersistenceMode,
    retryPersistentStore: @escaping () throws -> Void = {
      _ = try LensDatabase.make()
    },
    relaunch: @escaping @MainActor () throws -> Void = PersistenceHealth.relaunchLens,
  ) {
    self.mode = mode
    self.retryPersistentStore = retryPersistentStore
    self.relaunch = relaunch
  }

  func performRecoveryAction() {
    switch mode {
    case .persistent:
      break
    case .safeMode:
      retry()
    case .relaunchRequired:
      relaunchApplication()
    }
  }

  private func retry() {
    do {
      try retryPersistentStore()
      mode = .relaunchRequired()
    } catch {
      mode = .safeMode(reason: error.localizedDescription)
    }
  }

  private func relaunchApplication() {
    do {
      try relaunch()
    } catch {
      mode = .relaunchRequired(error: error.localizedDescription)
    }
  }

  private static func relaunchLens() throws {
    let process = Process()
    let errorPipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-n", Bundle.main.bundlePath]
    process.standardError = errorPipe
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
      let details = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      throw PersistenceRelaunchError(status: process.terminationStatus, details: details)
    }
    NSApp.terminate(nil)
  }
}

nonisolated enum PersistenceNotice: Equatable, Sendable {
  case configurationNotSaved(String)
  case mutedHostsNotSaved(String)
  case activeSpaceNotSaved(String)

  var title: String {
    String(localized: "Change Not Saved")
  }

  var message: String {
    switch self {
    case let .configurationNotSaved(message):
      String(localized: "The proxy setting applies to this session, but Lens could not save it. \(message)")

    case let .mutedHostsNotSaved(message):
      String(
        localized: """
          The Muted Hosts change is active now, but it may be lost when you switch Spaces or quit Lens. \(message)
          """
      )

    case let .activeSpaceNotSaved(message):
      String(localized: "Lens switched Spaces, but could not save that selection for the next launch. \(message)")
    }
  }
}
