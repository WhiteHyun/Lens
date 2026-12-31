import AppKit
import LensCoreKit
import LensDatabase
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import LensSync
import LensTelemetry

MainActor.assumeIsolated {
  CrashReports.start(process: .core)
}

let info = Bundle.main.infoDictionary ?? [:]
let version = info["CFBundleShortVersionString"] as? String ?? "dev"
let appVersion = (info["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version

let approvals: ApprovalNotifications = .init()

let database: CoreDatabase = .init { try LensDatabase.make(eraseDatabaseOnSchemaChange: false) }

let sync: CoreSync? = PersonalSyncEngine.currentProcessCanAccessContainer
  ? CoreSync(database: database, defaults: UserDefaults(suiteName: LensPreferences.domain) ?? .standard)
  : nil

let syncFollowed: (@MainActor (Bool) async -> Void)? =
  if let sync {
    { followed in await sync.setFollowed(followed) }
  } else {
    nil
  }

@MainActor
enum CoreStores {
  private static var stores: PersistenceManager?

  static func writable() async -> PersistenceManager? {
    guard LensPreferences.coreOwnsDatabase(), let sync, await sync.runAlone() else { return nil }
    if let stores {
      return stores
    }
    guard let writer = try? database.writer() else { return nil }
    let opened = PersistenceManager(database: writer)
    stores = opened
    return opened
  }
}

let host: CoreHost = .init(
  databasePath: try? LensDatabase.liveDatabasePath(),
  appVersion: appVersion,
  appSignature: (info["LensTeamIdentifier"] as? String).map {
    PeerSignature.lens(bundleID: LensPreferences.domain, teamID: $0)
  },
  approvalPresenter: approvals.presenter,
  canAskForApproval: { await approvals.canAsk() },
  store: StoreService { try database.writer() },
  sync: sync?.client,
  sharing: sync?.sharing,
  syncFollowed: syncFollowed,
  writes: { await CoreStores.writable() },
  variableWrites: { LensPreferences.coreOwnsDatabase() ? try? database.writer() : nil },
  spaceAccess: .live(database: database, sync: sync),
  usage: CoreUsage.live(),
  matchCounts: .defaults(UserDefaults(suiteName: LensPreferences.domain) ?? .standard),
  proxyDevices: .defaults(UserDefaults(suiteName: LensPreferences.domain) ?? .standard),
)
host.onIdle = { exit(0) }
do {
  try host.start()
} catch {
  // launchd: restarts a job that fails, so exit 0 when another core has the socket.
  FileHandle.standardError.write(Data("LensCore couldn't start: \(error)\n".utf8))
  exit(0)
}

@MainActor
func requestApprovalPermissionIfNeeded() {
  if MCPSwitches.live.isEnabled(), MCPSwitches.live.allowsControl() {
    approvals.requestPermission()
  }
}

requestApprovalPermissionIfNeeded()

let settingsObserver = DistributedNotificationCenter.default().addObserver(
  forName: LensPreferences.mcpSettingsChanged,
  object: nil,
  queue: .main,
) { _ in
  MainActor.assumeIsolated {
    host.mcpSettingsChanged()
    requestApprovalPermissionIfNeeded()
  }
}

let privacyObserver = DistributedNotificationCenter.default().addObserver(
  forName: TelemetrySettings.changed,
  object: nil,
  queue: .main,
) { _ in
  MainActor.assumeIsolated {
    CrashReports.settingsChanged()
    host.telemetrySettingsChanged()
  }
}

signal(SIGTERM, SIG_IGN)
let termination: any DispatchSourceSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
  MainActor.assumeIsolated { host.saveUsage() }
  exit(0)
}

termination.resume()

NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
