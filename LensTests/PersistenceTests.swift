import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SpaceAccessClient
import SQLiteData
import Testing
import ThemeUI
@testable import Lens
@testable import ProxyEngine

private struct PersistenceTestError: LocalizedError {
  let message: String

  var errorDescription: String? {
    message
  }
}

@MainActor
struct ConfigurationRecordTests {
  @Test
  func `round trip with default values`() {
    let original = ProxyConfiguration()
    let record = ConfigurationRecord(from: original)
    let restored = record.toProxyConfiguration()

    #expect(restored == original)
  }

  @Test
  func `round trip with custom values`() {
    let original = ProxyConfiguration(
      port: 8080,
      bindAddress: "127.0.0.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 1_000_000,
      inspectedHosts: ["*.apple.com", "example.org"],
      maxPortRetries: 5,
    )
    let record = ConfigurationRecord(from: original)
    let restored = record.toProxyConfiguration()

    #expect(restored == original)
  }

  @Test
  func `update overwrites all fields`() {
    let initial = ProxyConfiguration()
    var record = ConfigurationRecord(from: initial)

    let updated = ProxyConfiguration(
      port: 7777,
      bindAddress: "192.168.1.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 500,
      inspectedHosts: ["blocked.com"],
      maxPortRetries: 3,
    )
    record.update(from: updated)

    #expect(record.port == 7777)
    #expect(record.bindAddress == "192.168.1.1")
    #expect(record.mitmEnabled == false)
    #expect(record.maxBodyCaptureSize == 500)
    #expect(record.toProxyConfiguration().inspectedHosts == ["blocked.com"])
    #expect(record.maxPortRetries == 3)
    #expect(record.toProxyConfiguration() == updated)
  }
}

@MainActor
struct BreakpointRuleRecordTests {
  @Test
  func `round trip glob rule`() {
    let ruleId = UUID()
    let original = BreakpointRule(
      id: ruleId,
      isEnabled: true,
      name: "Block API",
      matchPattern: "*.api.example.com/*",
      matchMethod: "POST",
      matchMode: .glob,
      interceptRequest: true,
      interceptResponse: false,
    )
    let record = BreakpointRuleRecord(from: original, sortOrder: 0)
    let restored = record.toBreakpointRule()

    #expect(restored == original)
  }

  @Test
  func `round trip regex rule`() {
    let ruleId = UUID()
    let original = BreakpointRule(
      id: ruleId,
      isEnabled: false,
      name: "Regex Match",
      matchPattern: "api\\.example\\.com/v[0-9]+",
      matchMethod: nil,
      matchMode: .regex,
      interceptRequest: false,
      interceptResponse: true,
    )
    let record = BreakpointRuleRecord(from: original, sortOrder: 5)
    let restored = record.toBreakpointRule()

    #expect(restored == original)
  }

  @Test
  func `round trip nil pattern and method`() {
    let original = BreakpointRule(
      name: "Catch All",
      matchPattern: nil,
      matchMethod: nil,
    )
    let record = BreakpointRuleRecord(from: original, sortOrder: 0)
    let restored = record.toBreakpointRule()

    #expect(restored.name == "Catch All")
    #expect(restored.matchPattern == nil)
    #expect(restored.matchMethod == nil)
  }

  @Test
  func `sort order preserved`() {
    let rule = BreakpointRule(name: "Test")
    let record = BreakpointRuleRecord(from: rule, sortOrder: 42)

    #expect(record.sortOrder == 42)
  }
}

@MainActor
struct AppStatePersistenceInitTests {
  private func makeManager() throws -> PersistenceManager {
    try PersistenceManager(database: LensDatabase.makeTemporary())
  }

  @Test
  func `init with breakpoint rules applied`() {
    let rules = [
      BreakpointRule(name: "Rule A"),
      BreakpointRule(name: "Rule B"),
    ]
    let appState = AppState(breakpointRules: rules)

    #expect(appState.coordinator.breakpointEngine.rules.count == 2)
    #expect(appState.coordinator.breakpointEngine.rules[0] == rules[0])
    #expect(appState.coordinator.breakpointEngine.rules[1] == rules[1])
  }

  @Test
  func `init with custom configuration`() {
    let config = ProxyConfiguration(port: 7777, mitmEnabled: false)
    let appState = AppState(configuration: config)

    #expect(appState.proxyConfiguration == config)
    #expect(appState.coordinator.breakpointEngine.rules.isEmpty)
  }

  @Test
  func `init with defaults has empty rules`() {
    let appState = AppState()

    #expect(appState.proxyConfiguration == ProxyConfiguration())
    #expect(appState.coordinator.breakpointEngine.rules.isEmpty)
  }

  @Test
  func `configuration changes persist without main window listener`() throws {
    let persistence = try makeManager()
    let appState = AppState(persistence: persistence)
    let configuration = ProxyConfiguration(
      port: 8181,
      bindAddress: "127.0.0.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 2_000_000,
      inspectedHosts: ["ignored.test"],
    )

    appState.proxyConfiguration = configuration

    #expect(persistence.loadConfiguration() == configuration)
  }
}

@MainActor
struct LensDatabaseTests {
  @Test
  func `live database path is app specific`() throws {
    let supportDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("LensDatabasePath-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: supportDirectory) }

    let path = try LensDatabase.liveDatabasePath(
      applicationSupportDirectory: supportDirectory,
      cloudKitEnvironment: "Production",
      appDataFolder: "Lens",
    )
    let lensDirectory = supportDirectory.appendingPathComponent("Lens", isDirectory: true)

    #expect(path == lensDirectory.appendingPathComponent("Lens.sqlite").path)
    #expect(FileManager.default.fileExists(atPath: lensDirectory.path))
    #expect(!path.hasSuffix("SQLiteData.db"))
  }

  @Test
  func `a development build keeps its database apart from production`() throws {
    let supportDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("LensDatabasePath-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: supportDirectory) }

    let development = try LensDatabase.liveDatabasePath(
      applicationSupportDirectory: supportDirectory,
      cloudKitEnvironment: "Development",
    )
    let production = try LensDatabase.liveDatabasePath(
      applicationSupportDirectory: supportDirectory,
      cloudKitEnvironment: "Production",
    )

    #expect(development == supportDirectory.appendingPathComponent("Lens Development/Lens.sqlite").path)
    #expect(development != production)
    #expect(LensDatabase.dataDirectoryName(cloudKitEnvironment: nil, appDataFolder: "Lens") == "Lens")
  }

  @Test
  func `a development build on Production keeps its database apart from the release`() {
    #expect(LensDatabase.dataDirectoryName(cloudKitEnvironment: "Production", appDataFolder: "Lens") == "Lens")
    #expect(LensDatabase.dataDirectoryName(cloudKitEnvironment: "Production", appDataFolder: "Lens Dev") == "Lens Dev")
    #expect(LensDatabase.dataDirectoryName(cloudKitEnvironment: "Development", appDataFolder: "Lens Dev")
      == "Lens Development")
  }
}

@MainActor
struct PersistenceHealthTests {
  @Test
  func `bootstrap uses persistent database when it opens`() throws {
    let persistentDatabase = try LensDatabase.makeTemporary()
    var madeTemporaryFallback = false

    let result = try PersistenceBootstrap.start(
      persistentStore: { persistentDatabase },
      temporaryStore: {
        madeTemporaryFallback = true
        return try LensDatabase.makeTemporary()
      },
    )

    expectNoDifference(result.mode, .persistent)
    #expect(!madeTemporaryFallback)
    #expect(!result.mode.requiresAttention)
  }

  @Test
  func `bootstrap enters safe mode when persistent database fails`() throws {
    let result = try PersistenceBootstrap.start(
      persistentStore: { throw PersistenceTestError(message: "Persistent store unavailable") },
      temporaryStore: { try LensDatabase.makeTemporary() },
    )

    expectNoDifference(result.mode, .safeMode(reason: "Persistent store unavailable"))
    #expect(result.mode.requiresAttention)
    #expect(result.mode.message.contains("temporary"))
  }

  @Test
  func `retry transitions safe mode to relaunch required`() {
    var didRelaunch = false
    let health = PersistenceHealth(
      mode: .safeMode(reason: "Unavailable"),
      retryPersistentStore: {
      },
      relaunch: { didRelaunch = true },
    )

    health.performRecoveryAction()
    expectNoDifference(health.mode, .relaunchRequired())

    health.performRecoveryAction()
    #expect(didRelaunch)
  }

  @Test
  func `failed retry remains in safe mode with latest reason`() {
    let health = PersistenceHealth(
      mode: .safeMode(reason: "Original failure"),
      retryPersistentStore: { throw PersistenceTestError(message: "Still unavailable") },
      relaunch: {
      },
    )

    health.performRecoveryAction()

    expectNoDifference(health.mode, .safeMode(reason: "Still unavailable"))
  }

  @Test
  func `failed relaunch keeps the recovery action available`() {
    let health = PersistenceHealth(
      mode: .relaunchRequired(),
      relaunch: { throw PersistenceTestError(message: "Launch Services unavailable") },
    )

    health.performRecoveryAction()

    expectNoDifference(health.mode, .relaunchRequired(error: "Launch Services unavailable"))
  }

  @Test
  func `configuration save failure becomes a structured notice`() {
    var appPersistence = AppPersistenceClient.noop
    appPersistence.saveConfiguration = { _ in
      throw PersistenceTestError(message: "Disk is read-only")
    }
    let appState = AppState(appPersistence: appPersistence)

    appState.proxyConfiguration = ProxyConfiguration(port: 8181)

    expectNoDifference(
      appState.persistenceNotice,
      .configurationNotSaved("Disk is read-only"),
    )
  }

  @Test
  func `muted host save failure becomes a structured notice`() {
    var runtimePersistence = SpaceRuntimePersistenceClient.noop
    runtimePersistence.saveMutedHosts = { _, _ in
      throw PersistenceTestError(message: "Database write failed")
    }
    let appState = AppState(spaceRuntimePersistence: runtimePersistence)

    appState.toggleMute(host: "quiet.test")
    appState.flushActiveSpaceRuntime()

    expectNoDifference(
      appState.persistenceNotice,
      .mutedHostsNotSaved("Database write failed"),
    )
    #expect(appState.persistenceNotice?.message.contains("may be lost when you switch Spaces or quit Lens") == true)
  }

  @Test
  func `active space save failure after sync becomes a structured notice`() {
    let removedSpace = Space(id: UUID(), name: "Removed")
    var appPersistence = AppPersistenceClient.noop
    appPersistence.loadSpaces = { [.makeDefault()] }
    appPersistence.saveActiveSpaceId = { _ in
      throw PersistenceTestError(message: "Active Space write failed")
    }
    let appState = AppState(
      spaces: [.makeDefault(), removedSpace],
      activeSpaceId: removedSpace.id,
      appPersistence: appPersistence,
    )

    appState.reloadWorkspaceAfterSync()

    expectNoDifference(
      appState.persistenceNotice,
      .activeSpaceNotSaved("Active Space write failed"),
    )
    #expect(appState.activeSpaceId == Space.defaultID)
  }
}

@MainActor
struct PersistenceManagerTests {
  private func makeManager() throws -> PersistenceManager {
    let manager = try PersistenceManager(database: LensDatabase.makeTemporary())
    manager.ensureDefaultSpace()
    return manager
  }

  @Test
  func `load configuration returns default when empty`() throws {
    let manager = try makeManager()
    let config = manager.loadConfiguration()

    #expect(config == ProxyConfiguration())
  }

  @Test
  func `save and load configuration round trip`() throws {
    let manager = try makeManager()
    let custom = ProxyConfiguration(
      port: 8080,
      bindAddress: "127.0.0.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 2_000_000,
      inspectedHosts: ["*.local", "test.com"],
      maxPortRetries: 5,
    )

    manager.saveConfiguration(custom)
    let loaded = manager.loadConfiguration()

    #expect(loaded == custom)
  }

  @Test
  func `save configuration upserts single row`() throws {
    let manager = try makeManager()

    let first = ProxyConfiguration(port: 1111)
    manager.saveConfiguration(first)
    #expect(manager.loadConfiguration().port == 1111)

    let second = ProxyConfiguration(port: 2222)
    manager.saveConfiguration(second)
    #expect(manager.loadConfiguration().port == 2222)

    let third = ProxyConfiguration(port: 3333)
    manager.saveConfiguration(third)
    #expect(manager.loadConfiguration().port == 3333)
  }

  @Test
  func `load breakpoint rules returns empty when none`() throws {
    let manager = try makeManager()
    let rules = manager.loadBreakpointRules(forSpace: Space.defaultID)

    #expect(rules.isEmpty)
  }

  @Test
  func `save and load breakpoint rules round trip`() throws {
    let manager = try makeManager()
    let rules = [
      BreakpointRule(name: "Rule A", matchPattern: "*.example.com/*"),
      BreakpointRule(name: "Rule B", matchMode: .regex, interceptResponse: true),
      BreakpointRule(name: "Rule C", matchMethod: "POST"),
    ]

    manager.saveBreakpointRules(rules, forSpace: Space.defaultID)
    let loaded = manager.loadBreakpointRules(forSpace: Space.defaultID)

    #expect(loaded.count == 3)
    #expect(loaded[0] == rules[0])
    #expect(loaded[1] == rules[1])
    #expect(loaded[2] == rules[2])
  }

  @Test
  func `save breakpoint rules preserves order`() throws {
    let manager = try makeManager()
    let rules = (0 ..< 10).map { i in
      BreakpointRule(name: "Rule \(i)")
    }

    manager.saveBreakpointRules(rules, forSpace: Space.defaultID)
    let loaded = manager.loadBreakpointRules(forSpace: Space.defaultID)

    #expect(loaded.count == 10)
    for (index, rule) in loaded.enumerated() {
      #expect(rule.name == "Rule \(index)")
    }
  }

  @Test
  func `save breakpoint rules replaces existing`() throws {
    let manager = try makeManager()

    let initial = [
      BreakpointRule(name: "Old A"),
      BreakpointRule(name: "Old B"),
      BreakpointRule(name: "Old C"),
    ]
    manager.saveBreakpointRules(initial, forSpace: Space.defaultID)
    #expect(manager.loadBreakpointRules(forSpace: Space.defaultID).count == 3)

    let replacement = [BreakpointRule(name: "New Only")]
    manager.saveBreakpointRules(replacement, forSpace: Space.defaultID)
    let loaded = manager.loadBreakpointRules(forSpace: Space.defaultID)

    #expect(loaded.count == 1)
    #expect(loaded[0].name == "New Only")
  }

  @Test
  func `save empty breakpoint rules clears all`() throws {
    let manager = try makeManager()
    let rules = [
      BreakpointRule(name: "Rule 1"),
      BreakpointRule(name: "Rule 2"),
    ]

    manager.saveBreakpointRules(rules, forSpace: Space.defaultID)
    #expect(manager.loadBreakpointRules(forSpace: Space.defaultID).count == 2)

    manager.saveBreakpointRules([], forSpace: Space.defaultID)
    #expect(manager.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
  }

  @Test
  func `active space id defaults to sentinel then round trips`() throws {
    let manager = try makeManager()
    #expect(manager.loadActiveSpaceId() == Space.defaultID)

    let other = UUID()
    manager.saveActiveSpaceId(other)
    #expect(manager.loadActiveSpaceId() == other)
  }

  @Test
  func `the excluded hosts of an older store become an empty inspected list`() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lens-InspectedHosts-\(UUID().uuidString).sqlite")
      .path
    let database = try SQLiteData.defaultDatabase(path: path)
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add Sent by Lens to saved transactions")
    try database.write { db in
      try #sql(
        """
        INSERT OR REPLACE INTO "configurationRecords" (
          "id", "activeSpaceId", "port", "bindAddress", "mitmEnabled",
          "maxBodyCaptureSize", "excludedHostsData", "maxPortRetries"
        )
        VALUES (1, \(Space.defaultID), 9191, '0.0.0.0', 1, 1024, X'5B226170706C652E636F6D225D', 10)
        """
      )
      .execute(db)
    }

    try migrator.migrate(database)

    let configuration = PersistenceManager(database: database).loadConfiguration()
    #expect(configuration.port == 9191)
    #expect(configuration.inspectedHosts.isEmpty)
  }

  @Test
  func `ensure default space is idempotent and adopts legacy rows`() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lens-LegacySpace-\(UUID().uuidString).sqlite")
      .path
    let database = try SQLiteData.defaultDatabase(path: path)
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add modified response columns for PS-118")
    let manager = PersistenceManager(database: database)
    try database.write { db in
      try #sql(
        """
        INSERT INTO "breakpointRuleRecords" (
          "id", "spaceId", "isEnabled", "name", "matchModeRawValue",
          "interceptRequest", "interceptResponse", "sortOrder"
        )
        VALUES (\(UUID()), \(Space.defaultID), 1, 'Legacy', 'glob', 1, 0, 0)
        """
      )
      .execute(db)
    }

    try migrator.migrate(database)
    manager.ensureDefaultSpace()
    manager.ensureDefaultSpace()

    let spaces = manager.loadSpaces()
    #expect(spaces.count == 1)
    #expect(spaces.first?.id == Space.defaultID)
    #expect(manager.loadBreakpointRules(forSpace: Space.defaultID).map(\.name) == ["Legacy"])
  }

  @Test
  func `saving one space's rules leaves another space intact`() throws {
    let manager = try makeManager()
    let spaceA = UUID()
    let spaceB = UUID()
    manager.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    manager.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))

    manager.saveBreakpointRules([BreakpointRule(name: "A1"), BreakpointRule(name: "A2")], forSpace: spaceA)
    manager.saveBreakpointRules([BreakpointRule(name: "B1")], forSpace: spaceB)

    #expect(manager.loadBreakpointRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadBreakpointRules(forSpace: spaceB).map(\.name) == ["B1"])

    manager.saveBreakpointRules([], forSpace: spaceB)
    #expect(manager.loadBreakpointRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadBreakpointRules(forSpace: spaceB).isEmpty)
  }

  @Test
  func `saving one space's map local rules leaves another space intact`() throws {
    let manager = try makeManager()
    let spaceA = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002101"))
    let spaceB = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002102"))
    manager.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    manager.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))

    manager.saveMapLocalRules([
      MapLocalRule(name: "A1", localPath: "/tmp/a1.json"),
      MapLocalRule(name: "A2", localPath: "/tmp/a2.json"),
    ], forSpace: spaceA)
    manager.saveMapLocalRules([
      MapLocalRule(name: "B1", localPath: "/tmp/b1.json")
    ], forSpace: spaceB)

    #expect(manager.loadMapLocalRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadMapLocalRules(forSpace: spaceB).map(\.name) == ["B1"])

    manager.saveMapLocalRules([], forSpace: spaceB)
    #expect(manager.loadMapLocalRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadMapLocalRules(forSpace: spaceB).isEmpty)
  }

  @Test
  func `saving one space's rewrite rules leaves another space intact`() throws {
    let manager = try makeManager()
    let spaceA = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002201"))
    let spaceB = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002202"))
    manager.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    manager.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))

    manager.saveRewriteRules([
      RewriteRule(name: "A1"),
      RewriteRule(name: "A2"),
    ], forSpace: spaceA)
    manager.saveRewriteRules([
      RewriteRule(name: "B1")
    ], forSpace: spaceB)

    #expect(manager.loadRewriteRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadRewriteRules(forSpace: spaceB).map(\.name) == ["B1"])

    manager.saveRewriteRules([], forSpace: spaceB)
    #expect(manager.loadRewriteRules(forSpace: spaceA).map(\.name) == ["A1", "A2"])
    #expect(manager.loadRewriteRules(forSpace: spaceB).isEmpty)
  }

  @Test
  func `delete space cascades all scoped persistence`() throws {
    let manager = try makeManager()
    let space = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002301"))
    let themeData = try JSONEncoder().encode(ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [ThemeManager.ThemeSnapshot.Dot(baseHex: "#EF8C62", x: 0.1, y: -0.1, shade: 1)],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: 0,
    ))
    manager.saveSpace(Space(id: space, name: "Temp"))
    manager.saveActiveSpaceId(space)
    manager.saveBreakpointRules([BreakpointRule(name: "R")], forSpace: space)
    manager.saveMapLocalRules([MapLocalRule(name: "M", localPath: "/tmp/m.json")], forSpace: space)
    manager.saveRewriteRules([RewriteRule(name: "W")], forSpace: space)
    manager.saveMutedHosts(["x.com"], forSpace: space)
    manager.saveSpaceTheme(themeData, forSpace: space)

    manager.deleteSpace(space)

    #expect(manager.loadActiveSpaceId() == Space.defaultID)
    #expect(manager.loadBreakpointRules(forSpace: space).isEmpty)
    #expect(manager.loadMapLocalRules(forSpace: space).isEmpty)
    #expect(manager.loadRewriteRules(forSpace: space).isEmpty)
    #expect(manager.loadMutedHosts(forSpace: space).isEmpty)
    #expect(manager.loadSpaceThemes()[space] == nil)
    #expect(!manager.loadSpaces().contains { $0.id == space })
  }

  @Test
  func `space theme writes loads and deletes through SQLiteData`() throws {
    let manager = try makeManager()
    let snapshot = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [ThemeManager.ThemeSnapshot.Dot(baseHex: "#EF6297", x: -0.12, y: 0.14, shade: 0.9)],
      intensity: 0.65,
      noise: 0.25,
      activeDotIndex: 0,
    )
    let data = try JSONEncoder().encode(snapshot)

    manager.saveSpaceTheme(data, forSpace: Space.defaultID)
    #expect(manager.loadSpaceThemes()[Space.defaultID] == data)

    manager.saveSpaceTheme(nil, forSpace: Space.defaultID)
    #expect(manager.loadSpaceThemes()[Space.defaultID] == nil)
  }
}

@MainActor
struct AppStateSpaceSwitchingTests {
  private func makeManager() throws -> PersistenceManager {
    try PersistenceManager(database: LensDatabase.makeTemporary())
  }

  @Test
  func `failed active space persistence does not switch the live runtime`() {
    let otherSpace = Space(id: UUID(), name: "Other")
    var loadedSpaceIds = [UUID]()
    var spacePersistence = SpacePersistenceClient.noop
    spacePersistence.reloadSpaces = { [.makeDefault(), otherSpace] }
    spacePersistence.saveActiveSpaceId = { _ in
      throw PersistenceTestError(message: "Active Space write failed")
    }
    var runtimePersistence = SpaceRuntimePersistenceClient.noop
    runtimePersistence.load = { spaceId in
      loadedSpaceIds.append(spaceId)
      return SpaceRuntimeSnapshot(
        breakpointRules: [BreakpointRule(name: "Rejected runtime")],
        mapLocalRules: [],
        mutedHosts: ["rejected.test"],
        rewriteRules: [],
      )
    }
    let appState = AppState(
      breakpointRules: [BreakpointRule(name: "Current runtime")],
      spaces: [.makeDefault(), otherSpace],
      spacePersistence: spacePersistence,
      spaceRuntimePersistence: runtimePersistence,
    )

    appState.switchSpace(to: otherSpace.id)

    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(loadedSpaceIds, [])
    expectNoDifference(appState.coordinator.breakpointEngine.rules.map(\.name), ["Current runtime"])
    expectNoDifference(appState.mutedHosts, Set<String>())
  }

  @Test
  func `switching space loads rules saved by explicit commands`() async throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let spaceB = appState.createSpace(name: "B").id

    await appState.replaceBreakpointRules([BreakpointRule(name: "DefaultRule")], forSpace: Space.defaultID)
    appState.switchSpace(to: spaceB)

    #expect(appState.activeSpaceId == spaceB)
    #expect(appState.coordinator.breakpointEngine.rules.isEmpty)

    await appState.replaceBreakpointRules([BreakpointRule(name: "BRule")], forSpace: spaceB)
    appState.switchSpace(to: Space.defaultID)
    #expect(appState.coordinator.breakpointEngine.rules.map(\.name) == ["DefaultRule"])

    appState.switchSpace(to: spaceB)
    #expect(appState.coordinator.breakpointEngine.rules.map(\.name) == ["BRule"])
  }

  @Test
  func `deleting the active space falls back to default`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let temp = appState.createSpace(name: "Temp").id
    appState.switchSpace(to: temp)
    #expect(appState.activeSpaceId == temp)

    appState.deleteSpace(temp)

    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(!appState.spaces.contains { $0.id == temp })
  }

  @Test
  func `default space delete request is ignored`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    persistence.saveBreakpointRules([BreakpointRule(name: "Keep")], forSpace: Space.defaultID)
    let appState = AppState(persistence: persistence)

    appState.deleteSpace(Space.defaultID)

    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.spaces.contains { $0.id == Space.defaultID })
    #expect(persistence.loadSpaces().contains { $0.id == Space.defaultID })
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.name) == ["Keep"])
  }

  @Test
  func `switching to an unknown space id is a no-op`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    appState.coordinator.breakpointEngine.rules = [BreakpointRule(name: "Keep")]

    appState.switchSpace(to: UUID())

    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.coordinator.breakpointEngine.rules.map(\.name) == ["Keep"])
  }

  @Test
  func `active space setter routes through atomic switch`() async throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let spaceB = appState.createSpace(name: "B").id

    await appState.replaceBreakpointRules([BreakpointRule(name: "DefaultRule")], forSpace: Space.defaultID)
    appState.activeSpaceId = spaceB

    #expect(appState.activeSpaceId == spaceB)
    #expect(appState.coordinator.breakpointEngine.rules.isEmpty)

    await appState.replaceBreakpointRules([BreakpointRule(name: "BRule")], forSpace: spaceB)
    appState.activeSpaceId = Space.defaultID

    #expect(appState.coordinator.breakpointEngine.rules.map(\.name) == ["DefaultRule"])
    appState.activeSpaceId = spaceB
    #expect(appState.coordinator.breakpointEngine.rules.map(\.name) == ["BRule"])
  }

  @Test
  func `app persistence boundary writes autosave families independently`() async throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let spaceId = Space.defaultID
    let configuration = ProxyConfiguration(port: 9090, inspectedHosts: ["ignored.test"])

    appState.persistConfiguration(configuration)
    await appState.persistBreakpointRules([BreakpointRule(name: "Breakpoint")], forSpace: spaceId)
    await appState.persistMapLocalRules([MapLocalRule(name: "Map", localPath: "/tmp/mock.json")], forSpace: spaceId)
    await appState.persistRewriteRules([RewriteRule(name: "Rewrite")], forSpace: spaceId)
    appState.persistMutedHosts(["quiet.test"], forSpace: spaceId)

    #expect(persistence.loadConfiguration() == configuration)
    #expect(persistence.loadBreakpointRules(forSpace: spaceId).map(\.name) == ["Breakpoint"])
    #expect(persistence.loadMapLocalRules(forSpace: spaceId).map(\.name) == ["Map"])
    #expect(persistence.loadRewriteRules(forSpace: spaceId).map(\.name) == ["Rewrite"])
    #expect(persistence.loadMutedHosts(forSpace: spaceId) == ["quiet.test"])
  }

  @Test
  func `active space runtime flush persists only private muted hosts`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)

    appState.coordinator.breakpointEngine.rules = [BreakpointRule(name: "Breakpoint")]
    appState.coordinator.mapLocalEngine.rules = [MapLocalRule(name: "Map", localPath: "/tmp/mock.json")]
    appState.coordinator.rewriteEngine.rules = [RewriteRule(name: "Rewrite")]
    appState.toggleMute(host: "quiet.test")

    appState.flushActiveSpaceRuntime()

    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadMapLocalRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadRewriteRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadMutedHosts(forSpace: Space.defaultID) == ["quiet.test"])
  }

  @Test
  func `runtime autosave persists only muted hosts without a mounted view`() async throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence, runtimeAutosaveDelay: .milliseconds(10))

    appState.coordinator.breakpointEngine.rules = [BreakpointRule(name: "Breakpoint")]
    appState.coordinator.mapLocalEngine.rules = [MapLocalRule(name: "Map", localPath: "/tmp/mock.json")]
    appState.coordinator.rewriteEngine.rules = [RewriteRule(name: "Rewrite")]
    appState.toggleMute(host: "quiet.test")

    try await waitForRuntimeAutosave(of: appState, in: persistence)

    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadMapLocalRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadRewriteRules(forSpace: Space.defaultID).isEmpty)
    #expect(persistence.loadMutedHosts(forSpace: Space.defaultID) == ["quiet.test"])
  }

  @Test
  func `post-sync reload preserves a pending muted host edit`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(
      persistence: persistence,
      runtimeAutosaveDelay: .seconds(60),
    )

    appState.prepareWorkspaceForSync()
    appState.toggleMute(host: "during-sync.test")
    appState.reloadWorkspaceAfterSync()

    #expect(appState.mutedHosts == ["during-sync.test"])
    #expect(persistence.loadMutedHosts(forSpace: Space.defaultID) == ["during-sync.test"])
  }

  private func waitForRuntimeAutosave(
    of appState: AppState,
    in persistence: PersistenceManager,
    timeout: Duration = .seconds(1),
  ) async throws {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
      _ = appState.activeSpaceId
      if persistence.loadMutedHosts(forSpace: Space.defaultID) == ["quiet.test"] {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }
}
