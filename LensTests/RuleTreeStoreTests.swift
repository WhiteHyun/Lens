import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SpaceManagementClient
import SQLiteData
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct RuleTreeStoreTests {
  private let space: UUID = Space.defaultID

  private nonisolated func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private func makePersistence() throws -> PersistenceManager {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceMapLocalRules([MapLocalRule(id: id(1), name: "ml")], forSpace: space)
    _ = try persistence.replaceRewriteRules([RewriteRule(id: id(2), name: "rw")], forSpace: space)
    _ = try persistence.replaceBreakpointRules([BreakpointRule(id: id(3), name: "bp")], forSpace: space)
    return persistence
  }

  @Test
  func `a new folder goes to the end of its parent and rules move into it`() throws {
    let persistence = try makePersistence()

    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(2)), toFolder: id(100), at: 0, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(3)), toFolder: nil, at: 0, inSpace: space)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(3)), .rule(id(1)), .folder(id(100))])
    #expect(tree.items(in: id(100)) == [.rule(id(2))])
    #expect(tree.appliedRules(.rewrite) == [.init(id: id(2), isActive: true)])
  }

  @Test
  func `placing rules puts each at the end of its folder, in order, in one write`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "A", parentFolderID: nil, inSpace: space)
    try persistence.createRuleFolder(id: id(101), name: "B", parentFolderID: nil, inSpace: space)

    try persistence.placeRules(
      [
        RulePlacement(ruleID: id(1), folderID: id(100)),
        RulePlacement(ruleID: id(3), folderID: id(101)),
        RulePlacement(ruleID: id(2), folderID: id(100)),
      ],
      inSpace: space,
    )

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.folder(id(100)), .folder(id(101))])
    #expect(tree.items(in: id(100)) == [.rule(id(1)), .rule(id(2))])
    #expect(tree.items(in: id(101)) == [.rule(id(3))])
  }

  @Test
  func `placing a rule twice leaves it at the end of the last folder`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "A", parentFolderID: nil, inSpace: space)
    try persistence.createRuleFolder(id: id(101), name: "B", parentFolderID: nil, inSpace: space)

    try persistence.placeRules(
      [
        RulePlacement(ruleID: id(1), folderID: id(100)),
        RulePlacement(ruleID: id(2), folderID: id(100)),
        RulePlacement(ruleID: id(1), folderID: id(101)),
      ],
      inSpace: space,
    )

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(3)), .folder(id(100)), .folder(id(101))])
    #expect(tree.items(in: id(100)) == [.rule(id(2))])
    #expect(tree.items(in: id(101)) == [.rule(id(1))])
  }

  @Test
  func `placing a rule that's gone changes nothing`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "A", parentFolderID: nil, inSpace: space)

    #expect(throws: RulePersistenceError.ruleTreeItemUnavailable) {
      try persistence.placeRules(
        [RulePlacement(ruleID: id(1), folderID: id(100)), RulePlacement(ruleID: id(9), folderID: id(100))],
        inSpace: space,
      )
    }
    #expect(try persistence.loadRuleTree(forSpace: space).items(in: id(100)).isEmpty)
  }

  @Test
  func `a folder can't move into itself or a folder inside it`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Outer", parentFolderID: nil, inSpace: space)
    try persistence.createRuleFolder(id: id(101), name: "Inner", parentFolderID: id(100), inSpace: space)

    #expect(throws: RulePersistenceError.self) {
      try persistence.moveRuleTreeItem(.folder(id(100)), toFolder: id(101), at: 0, inSpace: space)
    }
    #expect(try persistence.loadRuleTree(forSpace: space).items(in: id(100)) == [.folder(id(101))])
  }

  @Test
  func `a folder can be renamed and switched off, keeping its rules' own switches`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(1)), toFolder: id(100), at: 0, inSpace: space)

    try persistence.renameRuleFolder(id: id(100), name: "Payments", inSpace: space)
    try persistence.setRuleFolderEnabled(id: id(100), isEnabled: false, inSpace: space)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.folder(id(100))?.name == "Payments")
    #expect(tree.appliedRules(.mapLocal) == [.init(id: id(1), isActive: false)])
    #expect(tree.rule(id(1))?.isEnabled == true)
  }

  @Test
  func `deleting a folder deletes what it holds and closes the gap`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Outer", parentFolderID: nil, inSpace: space)
    try persistence.createRuleFolder(id: id(101), name: "Inner", parentFolderID: id(100), inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(1)), toFolder: id(101), at: 0, inSpace: space)
    try persistence.moveRuleTreeItem(.folder(id(100)), toFolder: nil, at: 0, inSpace: space)

    try persistence.deleteRuleTreeItem(.folder(id(100)), inSpace: space)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(2)), .rule(id(3))])
    #expect(tree.folder(id(101)) == nil)
    #expect(persistence.loadMapLocalRules(forSpace: space).isEmpty)
    #expect(tree.rule(id(2))?.sortOrder == 0)
  }

  private let pro: RuleDevice = .init(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
  private let duo: RuleDevice = .init(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))

  @Test
  func `devices are chosen for a rule of any kind and for a folder, and taken back`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    let items: [RuleTree.Item] = [.rule(id(1)), .rule(id(2)), .rule(id(3)), .folder(id(100))]

    for item in items {
      try persistence.setRuleDevices([pro, duo], for: item, inSpace: space)
    }
    var tree = try persistence.loadRuleTree(forSpace: space)
    for item in items {
      expectNoDifference(tree.ownDevices(of: item), [pro, duo])
    }

    try persistence.setRuleDevices([], for: .rule(id(1)), inSpace: space)
    try persistence.setRuleDevices(nil, for: .folder(id(100)), inSpace: space)
    tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.ownDevices(of: .rule(id(1))) == [])
    #expect(tree.ownDevices(of: .folder(id(100))) == nil)
    #expect(try stored(persistence).devices.map(\.id) == [id(2), id(3)])
  }

  @Test
  func `saving, moving and switching a rule keep its devices`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    try persistence.setRuleDevices([pro], for: .rule(id(1)), inSpace: space)

    var edited = MapLocalRule(id: id(1), name: "edited")
    edited.isEnabled = false
    _ = try persistence.replaceMapLocalRules([edited], forSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(1)), toFolder: id(100), at: 0, inSpace: space)

    try expectNoDifference(persistence.loadRuleTree(forSpace: space).ownDevices(of: .rule(id(1))), [pro])
  }

  @Test
  func `devices chosen for a new rule are its own from the moment it is saved`() throws {
    let persistence = try makePersistence()

    try persistence.setRuleDevices([pro], for: .rule(id(9)), inSpace: space)
    _ = try persistence.replaceRewriteRules(
      [RewriteRule(id: id(2), name: "rw"), RewriteRule(id: id(9), name: "new")],
      forSpace: space,
    )

    let tree = try persistence.loadRuleTree(forSpace: space)
    expectNoDifference(tree.ruleDevices, [id(9): [pro]])
  }

  @Test
  func `a rule limited on another Mac applies to nothing here until somebody chooses`() throws {
    let persistence = try makePersistence()
    try persistence.database.write { db in
      try MapLocalRuleRecord.find(id(1)).update { $0.limitsToDevices = Bool?.some(true) }.execute(db)
    }

    try expectNoDifference(persistence.loadRuleTree(forSpace: space).ruleDevices, [id(1): []])

    try persistence.setRuleDevices([duo], for: .rule(id(1)), inSpace: space)
    try expectNoDifference(persistence.loadRuleTree(forSpace: space).ruleDevices, [id(1): [duo]])
  }

  @Test
  func `a rule or a folder that goes takes its devices along`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    for item in [RuleTree.Item.rule(id(1)), .rule(id(2)), .rule(id(3)), .folder(id(100))] {
      try persistence.setRuleDevices([pro], for: item, inSpace: space)
    }

    try persistence.database.write { db in
      try MapLocalRuleRecord.find(id(1)).delete().execute(db)
      try RewriteRuleRecord.find(id(2)).delete().execute(db)
      try RuleFolderRecord.find(id(100)).delete().execute(db)
    }

    #expect(try stored(persistence).devices.map(\.id) == [id(3)])
  }

  @Test
  func `a deleted folder comes back whole, where it was`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Outer", parentFolderID: nil, inSpace: space)
    try persistence.createRuleFolder(id: id(101), name: "Inner", parentFolderID: id(100), inSpace: space)
    var mock = MapLocalRule(id: id(1), name: "ml", localPath: "/tmp/ml.json")
    mock.isEnabled = false
    _ = try persistence.replaceMapLocalRules([mock], forSpace: space)
    _ = try persistence.setMapLocalFileBinding("/tmp/ml.json", forRule: id(1), inSpace: space)
    try persistence.setMapLocalSchemas([id(1): Data("{}".utf8)], forSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(1)), toFolder: id(101), at: 0, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(3)), toFolder: id(100), at: 0, inSpace: space)
    try persistence.setRuleFolderEnabled(id: id(100), isEnabled: false, inSpace: space)
    try persistence.setRuleDevices([pro], for: .folder(id(100)), inSpace: space)
    try persistence.setRuleDevices([duo], for: .rule(id(1)), inSpace: space)
    try persistence.moveRuleTreeItem(.folder(id(100)), toFolder: nil, at: 0, inSpace: space)
    let before = try stored(persistence)

    let removed = try persistence.rulesToRemove(.folder(id(100)), inSpace: space)
    try persistence.deleteRuleTreeItem(.folder(id(100)), inSpace: space)
    #expect(try persistence.loadRuleTree(forSpace: space).items(in: nil) == [.rule(id(2))])

    try persistence.restoreRules(removed)

    try expectNoDifference(stored(persistence), before)
    try persistence.renameRuleFolder(id: id(100), name: "Renamed", inSpace: space)
    try persistence.restoreRules(removed)
    #expect(try persistence.loadRuleTree(forSpace: space).folder(id(100))?.name == "Renamed")
  }

  @Test
  func `a deleted rule comes back between its neighbors, also after one more was added`() throws {
    let persistence = try makePersistence()
    let removed = try persistence.rulesToRemove(.rule(id(2)), inSpace: space)
    try persistence.deleteRuleTreeItem(.rule(id(2)), inSpace: space)
    #expect(persistence.loadRewriteRules(forSpace: space).isEmpty)
    _ = try persistence.replaceBreakpointRules(
      [BreakpointRule(id: id(3), name: "bp"), BreakpointRule(id: id(4), name: "bp4")],
      forSpace: space,
    )

    try persistence.restoreRules(removed)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(1)), .rule(id(2)), .rule(id(3)), .rule(id(4))])
    #expect(persistence.loadRewriteRules(forSpace: space).map(\.name) == ["rw"])
  }

  @Test
  func `a rule whose folder was deleted after it comes back at the end of the top level`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "Checkout", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(1)), toFolder: id(100), at: 0, inSpace: space)
    let removed = try persistence.rulesToRemove(.rule(id(1)), inSpace: space)
    try persistence.deleteRuleTreeItem(.rule(id(1)), inSpace: space)
    try persistence.deleteRuleTreeItem(.folder(id(100)), inSpace: space)

    try persistence.restoreRules(removed)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(2)), .rule(id(3)), .rule(id(1))])
    #expect(persistence.loadMapLocalRules(forSpace: space).map(\.name) == ["ml"])
  }

  @Test
  func `what isn't in the Space can't be deleted`() throws {
    let persistence = try makePersistence()
    #expect(throws: RulePersistenceError.ruleTreeItemUnavailable) {
      try persistence.deleteRuleTreeItem(.rule(id(9)), inSpace: space)
    }
    #expect(throws: RulePersistenceError.ruleFolderUnavailable) {
      _ = try persistence.rulesToRemove(.folder(id(9)), inSpace: space)
    }
  }

  private struct Stored: Equatable {
    var folders: [RuleFolderRecord]
    var mapLocal: [MapLocalRuleRecord]
    var rewrite: [RewriteRuleRecord]
    var breakpoints: [BreakpointRuleRecord]
    var files: [MapLocalFileBindingRecord]
    var schemas: [MapLocalRuleSchemaRecord]
    var devices: [RuleDeviceRecord]
  }

  private func stored(_ persistence: PersistenceManager) throws -> Stored {
    try persistence.database.read { db in
      try Stored(
        folders: RuleFolderRecord.order(by: \.id).fetchAll(db),
        mapLocal: MapLocalRuleRecord.order(by: \.id).fetchAll(db),
        rewrite: RewriteRuleRecord.order(by: \.id).fetchAll(db),
        breakpoints: BreakpointRuleRecord.order(by: \.id).fetchAll(db),
        files: MapLocalFileBindingRecord.order(by: \.id).fetchAll(db),
        schemas: MapLocalRuleSchemaRecord.order(by: \.id).fetchAll(db),
        devices: RuleDeviceRecord.order(by: \.id).fetchAll(db),
      )
    }
  }

  @Test
  func `reordering one kind swaps its rules between the places that kind already holds`() throws {
    let persistence = try makePersistence()
    _ = try persistence.replaceMapLocalRules(
      [MapLocalRule(id: id(1), name: "ml"), MapLocalRule(id: id(5), name: "ml5"), MapLocalRule(id: id(4), name: "ml4")],
      forSpace: space,
    )
    try persistence.moveRuleTreeItem(.rule(id(3)), toFolder: nil, at: 99, inSpace: space)
    try persistence.createRuleFolder(id: id(100), name: "F", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.folder(id(100)), toFolder: nil, at: 1, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(2)), toFolder: id(100), at: 0, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(5)), toFolder: id(100), at: 1, inSpace: space)
    _ = try persistence.replaceBreakpointRules([], forSpace: space)
    let before = try persistence.loadRuleTree(forSpace: space)
    #expect(before.items(in: nil) == [.rule(id(1)), .folder(id(100)), .rule(id(4))])

    let saved = try persistence.replaceMapLocalRules(
      [
        MapLocalRule(id: id(4), name: "ml4"),
        MapLocalRule(id: id(5), name: "ml5 renamed"),
        MapLocalRule(id: id(1), name: "ml"),
        MapLocalRule(id: id(6), name: "new"),
      ],
      forSpace: space,
    )

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(4)), .folder(id(100)), .rule(id(1)), .rule(id(6))])
    #expect(tree.items(in: id(100)) == [.rule(id(2)), .rule(id(5))])
    #expect(saved.map(\.id) == [id(4), id(5), id(1), id(6)])
    #expect(saved[1].name == "ml5 renamed")
  }

  @Test
  func `removing a kind's rules leaves the others where they are`() throws {
    let persistence = try makePersistence()
    try persistence.createRuleFolder(id: id(100), name: "F", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(2)), toFolder: id(100), at: 0, inSpace: space)

    _ = try persistence.replaceMapLocalRules([], forSpace: space)
    _ = try persistence.replaceRewriteRules([RewriteRule(id: id(2), name: "rw edited")], forSpace: space)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(3)), .folder(id(100))])
    #expect(tree.items(in: id(100)) == [.rule(id(2))])
  }

  @Test
  func `a new folder goes after the last item even when positions have gaps`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceMapLocalRules(
      [MapLocalRule(id: id(1), name: "a"), MapLocalRule(id: id(2), name: "b")],
      forSpace: space,
    )
    let last = id(2)
    try await database.write { db in
      try #sql(#"UPDATE "mapLocalRuleRecords" SET "sortOrder" = 7 WHERE "id" = \#(last)"#).execute(db)
    }

    try persistence.createRuleFolder(id: id(100), name: "Last", parentFolderID: nil, inSpace: space)

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.items(in: nil) == [.rule(id(1)), .rule(id(2)), .folder(id(100))])
  }

  private func persistenceWithWaitingRule() async throws -> (PersistenceManager, any DatabaseWriter) {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceMapLocalRules(
      [MapLocalRule(id: id(1), name: "a"), MapLocalRule(id: id(2), name: "b")],
      forSpace: space,
    )
    let missing = id(900)
    let waiting = id(2)
    try await database.write { db in
      try #sql(#"UPDATE "mapLocalRuleRecords" SET "folderId" = \#(missing), "sortOrder" = 0 WHERE "id" = \#(waiting)"#)
        .execute(db)
    }
    return (persistence, database)
  }

  @Test
  func `normalizing after sync orders a waiting rule without moving it out of its folder`() async throws {
    let (persistence, _) = try await persistenceWithWaitingRule()

    persistence.normalizeWorkspaceSortOrders()

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.rule(id(2))?.folderID == id(900))
    #expect(tree.items(in: nil).compactMap { tree.rule(id(for: $0))?.sortOrder } == [0, 1])
  }

  @Test
  func `reordering on a per-kind page honors the order when a rule's folder is missing`() async throws {
    let (persistence, _) = try await persistenceWithWaitingRule()

    _ = try persistence.replaceMapLocalRules(
      [MapLocalRule(id: id(2), name: "b"), MapLocalRule(id: id(1), name: "a")],
      forSpace: space,
    )

    let tree = try persistence.loadRuleTree(forSpace: space)
    #expect(tree.appliedRules(.mapLocal).map(\.id) == [id(2), id(1)])
    #expect(tree.items(in: nil).compactMap { tree.rule(id(for: $0))?.sortOrder } == [0, 1])
  }

  private func id(for item: RuleTree.Item) -> UUID {
    switch item {
    case let .rule(ruleID), let .folder(ruleID): ruleID
    }
  }

  @Test
  func `the Manage Spaces digest lists each kind in apply order`() throws {
    let persistence = try makePersistence()
    _ = try persistence.replaceMapLocalRules(
      [MapLocalRule(id: id(1), name: "first"), MapLocalRule(id: id(4), name: "second")],
      forSpace: space,
    )
    try persistence.createRuleFolder(id: id(100), name: "F", parentFolderID: nil, inSpace: space)
    try persistence.moveRuleTreeItem(.folder(id(100)), toFolder: nil, at: 0, inSpace: space)
    try persistence.moveRuleTreeItem(.rule(id(4)), toFolder: id(100), at: 0, inSpace: space)

    let names = persistence.loadRuleDigests(forSpace: space).filter { $0.kind == .mapLocal }.map(\.name)

    #expect(names == ["second", "first"])
  }

  @Test
  func `deleting a Space deletes its folders`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let other = id(500)
    persistence.saveSpace(Space(id: other, name: "Other", sortOrder: 1))
    try persistence.createRuleFolder(id: id(100), name: "F", parentFolderID: nil, inSpace: other)

    persistence.deleteSpace(other)

    let folders = try await database.read { db in try RuleFolderRecord.fetchCount(db) }
    #expect(folders == 0)
  }
}
