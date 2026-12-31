import APISpecKit
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ModelCodeKit
import ProxyConfigClient
import ProxyEngine
import RuleEditorFeature
import RulesClient
import Testing
@testable import RulesFeature

@MainActor
struct APISpecImportFeatureTests {
  static let yaml = """
    openapi: 3.1.0
    info: { title: Shop API, version: v2 }
    servers:
      - url: https://dev.shop.example
        description: Development
      - url: https://staging.shop.example
        description: Staging
    paths:
      /orders/{id}:
        get:
          summary: Read an order
          responses:
            '200':
              description: The order
              content:
                application/json:
                  example: { id: 1 }
            '404':
              description: No such order
              content:
                application/json:
                  examples:
                    unknown: { summary: The id names no order, value: { msg: not found } }
                    deleted: { summary: The order was deleted, value: { msg: gone } }
            default:
              description: Anything else
    """

  private static func temporaryDefaults() -> UserDefaults {
    UserDefaults(suiteName: "\(NSTemporaryDirectory())com.whitehyun.Lens.tests.\(UUID().uuidString)")!
  }

  private static func spec() throws -> APISpec {
    try APISpecReader.read(Data(yaml.utf8))
  }

  private func preview(
    inspected: [String] = ["dev.shop.example"],
    existing: [MapLocalRule] = [],
    ledger: APISpecLedger.Entry? = nil,
  ) throws -> APISpecImportFeature.State {
    try APISpecImportFeature.State(
      spec: Self.spec(),
      spaceID: Space.defaultID,
      existingRules: existing,
      ledger: ledger,
      inspectedHosts: inspected,
      isInspectionEnabled: true,
    )
  }

  @Test
  func `choosing a spec reads it and opens the preview with every server and scenario ticked`() async throws {
    let store = TestStore(initialState: RulesFeature.State()) {
      RulesFeature()
    } withDependencies: {
      $0.proxyConfig.load = { ProxyConfiguration(inspectedHosts: ["dev.shop.example"]) }
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.uuid = .incrementing
      $0.rules.mapLocalSchemas = { _ in [:] }
    }
    store.exhaustivity = .off

    await store.send(.importSpecTapped) { $0.isChoosingSpec = true }
    await store.send(.specLoaded(Data(Self.yaml.utf8), name: "shop")) { $0.isChoosingSpec = false }
    await store.receive(\.specRead)

    let preview = try #require(store.state.specImport)
    #expect(preview.spec.title == "Shop API")
    #expect(preview.selectedServers == ["https://dev.shop.example", "https://staging.shop.example"])
    #expect(preview.plan.rows.map(\.label) == ["200", "404 unknown", "404 deleted", "default"])
    #expect(preview.tickedCount == 4)
    #expect(preview.uninspectedHosts == ["staging.shop.example"])
    #expect(preview.canImport)
  }

  @Test
  func `a file that isn't an OpenAPI 3 spec says why`() async {
    let store = TestStore(initialState: RulesFeature.State()) {
      RulesFeature()
    }

    await store.send(.specLoaded(Data("swagger: '2.0'\npaths: {}".utf8), name: "old"))
    await store.receive(\.specFailed) {
      $0.alert = .specFailed("Swagger 2.0 specs aren't supported. Convert the spec to OpenAPI 3.")
    }
  }

  @Test
  func `a read-only Space offers no import`() async {
    var state = RulesFeature.State()
    state.access = .viewer
    let store = TestStore(initialState: state) {
      RulesFeature()
    }

    await store.send(.importSpecTapped)
  }

  @Test
  func `unticking a server narrows every pattern; with none, Import waits for one`() throws {
    var state = try preview()
    let both = try #require(state.plan.rows.first?.rule?.matchPattern)
    #expect(both.contains("staging"))

    state[isServerOn: "https://staging.shop.example"] = false
    let devOnly = try #require(state.plan.rows.first?.rule?.matchPattern)
    #expect(!devOnly.contains("staging"))
    #expect(state.uninspectedHosts.isEmpty)
    #expect(state.tickedCount == 4)

    state[isServerOn: "https://dev.shop.example"] = false
    #expect(state.needsServer)
    #expect(!state.canImport)
  }

  @Test
  func `what the person unticks stays unticked when the servers change`() throws {
    var state = try preview()
    let deleted = try #require(state.plan.rows.first { $0.label == "404 deleted" }).id
    let group = try #require(state.plan.groups.first).id

    state[isRowOn: deleted] = false
    #expect(!state[isGroupOn: group])
    #expect(state.tickedCount(inGroup: group) == (3, 4))

    state[isServerOn: "https://staging.shop.example"] = false
    #expect(!state[isRowOn: deleted])
    #expect(state.tickedCount == 3)

    state[isGroupOn: group] = true
    #expect(state.tickedCount == 4)
  }

  @Test
  func `the servers chosen last time are chosen again`() throws {
    let state = try preview(ledger: APISpecLedger.Entry(servers: ["https://staging.shop.example", "https://gone.example"]))

    #expect(state.selectedServers == ["https://staging.shop.example"])
  }

  @Test
  func `a spec imported before opens on what changed, with nothing ticked when nothing did`() throws {
    let first = try preview()
    let rules = first.plan.changes(selected: first.selection).rules.map(\.rule)
    let ledger = first.plan.ledgerEntry(selected: first.selection)
    let again = try preview(existing: rules, ledger: ledger)

    #expect(again.plan.count(.unchanged) == 4)
    #expect(again.selectableCount == 0)
    #expect(again.collapsedGroups == Set(again.plan.groups.map(\.id)))
    #expect(again.canImport)
    let inspected = try preview(inspected: ["dev.shop.example", "staging.shop.example"], existing: rules, ledger: ledger)
    #expect(!inspected.canImport)
  }

  private static let schemaYAML = """
    openapi: 3.0.3
    info: { title: Orders API, version: "1" }
    paths:
      /orders/{id}:
        get:
          responses:
            '200':
              description: The order
              content:
                application/json:
                  schema:
                    type: object
                    required: [id]
                    properties:
                      id: { type: integer, description: The order's number. }
                  example: { id: 1 }
            '404':
              description: No such order
              content:
                application/json:
                  example: { msg: not found }
    """

  private func schemaPreview(
    existing: [MapLocalRule] = [],
    ledger: APISpecLedger.Entry? = nil,
    schemas: [UUID: ModelSchema] = [:],
  ) throws -> APISpecImportFeature.State {
    try APISpecImportFeature.State(
      spec: APISpecReader.read(Data(Self.schemaYAML.utf8)),
      spaceID: Space.defaultID,
      existingRules: existing,
      ledger: ledger,
      inspectedHosts: [],
      isInspectionEnabled: true,
      existingSchemas: schemas,
    )
  }

  @Test
  func `rules imported before schemas were kept get theirs with nothing ticked`() async throws {
    let first = try schemaPreview()
    let rules = first.plan.changes(selected: first.selection).rules.map(\.rule)
    let ledger = first.plan.ledgerEntry(selected: first.selection)
    #expect(first.schemaChanges.count == 1)
    #expect(first.schemaOnlyCount == 0)

    let again = try schemaPreview(existing: rules, ledger: ledger)
    #expect(again.tickedCount == 0)
    #expect(again.schemaOnlyCount == 1)
    #expect(again.canImport)

    let written = LockIsolated<APISpecImportChanges?>(nil)
    var state = RulesFeature.State()
    state.specImport = again
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.rules.applySpecImport = { changes, _, _ in
        written.setValue(changes)
        return nil
      }
      $0.proxyConfig.load = { ProxyConfiguration() }
      $0.proxyConfig.save = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.specImport(.presented(.importTapped)))
    await store.receive(\.specImport.presented.applied)

    let changes = try #require(written.value)
    #expect(changes.rules.isEmpty)
    let schema = try #require(changes.schemas.values.first ?? nil)
    #expect(schema.properties.first?.schema.description == "The order's number.")
    #expect(schema.properties.first?.isRequired == true)

    let kept = try schemaPreview(existing: rules, ledger: ledger, schemas: changes.schemas.compactMapValues(\.self))
    #expect(kept.schemaOnlyCount == 0)
    #expect(!kept.canImport)
  }

  @Test
  func `a rule open with its model showing reads the schema the import kept`() async throws {
    let first = try schemaPreview()
    let rules = first.plan.changes(selected: first.selection).rules.map(\.rule)
    let rule = try #require(rules.first)
    let again = try schemaPreview(existing: rules, ledger: first.plan.ledgerEntry(selected: first.selection))
    let kept = ModelSchema(kind: .object, name: "Order")

    var state = RulesFeature.State()
    state.specImport = again
    var editor = MapLocalEditorFeature.State(mode: .edit(rule), spaceId: Space.defaultID, id: UUID(0))
    editor.showsModel = true
    state.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: rule)
    state.editor = .mapLocal(editor)
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.rules.applySpecImport = { _, _, _ in nil }
      $0.rules.mapLocalSchema = { id in id == rule.id ? kept : nil }
      $0.proxyConfig.load = { ProxyConfiguration() }
      $0.proxyConfig.save = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.specImport(.presented(.importTapped)))
    await store.receive(\.editor.mapLocal.modelSchemaLoaded)
    #expect(store.state.modelSchema == kept)
  }

  @Test
  func `Import writes the ticked rules, inspects the missing host and remembers the import`() async throws {
    let written = LockIsolated<APISpecImportChanges?>(nil)
    let saved = LockIsolated<ProxyConfiguration?>(nil)
    let defaults = Self.temporaryDefaults()
    var state = RulesFeature.State()
    state.specImport = try preview()
    state.searchText = "orders"
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.defaultAppStorage = defaults
      $0.rules.applySpecImport = { changes, _, _ in
        written.setValue(changes)
        return nil
      }
      $0.proxyConfig.load = { ProxyConfiguration(inspectedHosts: ["dev.shop.example"]) }
      $0.proxyConfig.save = { saved.setValue($0) }
    }
    store.exhaustivity = .off

    await store.send(.specImport(.presented(.importTapped)))
    await store.receive(\.specImport.applied)
    await store.receive(\.specImport.delegate.imported)

    let changes = try #require(written.value)
    #expect(changes.rules.count == 4)
    #expect(changes.rules.allSatisfy { !$0.rule.isEnabled })
    #expect(changes.folders.map(\.name) == ["Shop API", "GET /orders/{id}"])
    #expect(saved.value?.inspectedHosts == ["dev.shop.example", "staging.shop.example"])
    #expect(store.state.specImport == nil)
    expectNoDifference(store.state.collapsedFolders, Set(changes.folders.map(\.id)))

    let specFolder = changes.folders[0]
    var imported = RulesSnapshot(mapLocal: changes.rules.map(\.rule))
    let folders = changes.folders.map {
      RuleTree.Folder(id: $0.id, parentFolderID: $0.parentID, name: $0.name, sortOrder: 0)
    }
    imported.tree = RuleTree(folders: folders, rules: [])
    await store.send(.snapshotLoaded(imported))
    #expect(store.state.reveal?.row == .folder(specFolder.id))
    #expect(store.state.searchText.isEmpty)
    #expect(store.state.collapsedFolders.contains(specFolder.id))

    let ledger = APISpecLedgerStore.load(spaceID: Space.defaultID, from: defaults)
    #expect(ledger.specs.values.first?.rules.count == 4)
  }

  @Test
  func `only folders the import makes start closed`() async throws {
    let first = try preview()
    let operationFolder = try #require(first.plan.groups.first).id
    let initial = try APISpecImportFeature.State(
      spec: Self.spec(),
      spaceID: Space.defaultID,
      existingRules: [],
      ledger: nil,
      existingFolderIDs: [first.plan.specFolderID, operationFolder],
      inspectedHosts: ["dev.shop.example", "staging.shop.example"],
      isInspectionEnabled: true,
    )
    let store = TestStore(initialState: initial) {
      APISpecImportFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.rules.applySpecImport = { _, _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(.importTapped)
    await store.receive(\.delegate.imported) { _ in }
    #expect(store.state.newFolderIDs.isEmpty)
  }

  @Test
  func `importing a spec again shows the folder it has, as open as it was`() async throws {
    let first = try preview()
    let changes = first.plan.changes(selected: first.selection)
    let specFolder = first.plan.specFolderID
    let outer = RuleTree.Folder(id: UUID(100), name: "Shop", sortOrder: 0)
    let folders = changes.folders.map {
      RuleTree.Folder(id: $0.id, parentFolderID: $0.parentID ?? outer.id, name: $0.name, sortOrder: 0)
    }
    var state = RulesFeature.State()
    state.snapshot.mapLocal = changes.rules.map(\.rule)
    state.snapshot.tree = RuleTree(folders: [outer] + folders, rules: [])
    state.collapsedFolders = [outer.id]
    state.specImport = try APISpecImportFeature.State(
      spec: Self.spec(),
      spaceID: Space.defaultID,
      existingRules: state.snapshot.mapLocal,
      ledger: first.plan.ledgerEntry(selected: first.selection),
      existingFolderIDs: Set(state.snapshot.tree.folderIDs),
      inspectedHosts: ["dev.shop.example", "staging.shop.example"],
      isInspectionEnabled: true,
    )
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
    }
    store.exhaustivity = .off

    await store.send(.specImport(.presented(.delegate(.imported(folderID: specFolder, newFolderIDs: [])))))
    #expect(store.state.specImport == nil)
    #expect(store.state.reveal?.row == .folder(specFolder))
    #expect(store.state.collapsedFolders.isEmpty)
  }

  @Test
  func `the Import button follows the writes until they finish`() async throws {
    var preview = try preview()
    preview.addsInspectedHosts = false
    let store = TestStore(initialState: preview) {
      APISpecImportFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.rules.applySpecImport = { _, _, progress in
        await progress(APISpecImportProgress(done: 0, total: 3))
        await progress(APISpecImportProgress(done: 3, total: 3))
        return nil
      }
    }
    store.exhaustivity = .off

    await store.send(.importTapped) {
      $0.isApplying = true
    }
    await store.receive(\.progressed) {
      $0.progress = APISpecImportProgress(done: 0, total: 3)
    }
    await store.receive(\.progressed) {
      $0.progress = APISpecImportProgress(done: 3, total: 3)
    }
    await store.receive(\.applied) {
      $0.isApplying = false
      $0.progress = nil
    }
  }

  @Test
  func `Import leaves the hosts alone when asked to`() async throws {
    let saved = LockIsolated(false)
    var preview = try preview()
    preview.addsInspectedHosts = false
    let store = TestStore(initialState: preview) {
      APISpecImportFeature()
    } withDependencies: {
      $0.defaultAppStorage = Self.temporaryDefaults()
      $0.rules.applySpecImport = { _, _, _ in nil }
      $0.proxyConfig.save = { _ in saved.setValue(true) }
    }
    store.exhaustivity = .off

    await store.send(.importTapped)
    await store.receive(\.delegate.imported)
    #expect(!saved.value)
  }

  @Test
  func `a failed import keeps the preview open with the reason, and remembers nothing`() async throws {
    let defaults = Self.temporaryDefaults()
    let initial = try preview()
    let store = TestStore(initialState: initial) {
      APISpecImportFeature()
    } withDependencies: {
      $0.defaultAppStorage = defaults
      $0.rules.applySpecImport = { _, _, _ in "The Space is read-only." }
    }

    let folders = initial.plan.changes(selected: initial.selection).folders.map(\.id)
    await store.send(.importTapped) {
      $0.isApplying = true
      $0.newFolderIDs = folders
    }
    await store.receive(\.applied) {
      $0.isApplying = false
      $0.failure = "The Space is read-only."
    }
    #expect(APISpecLedgerStore.load(spaceID: Space.defaultID, from: defaults).specs.isEmpty)
  }

  @Test
  func `switching a scenario on switches its siblings for the same request off`() async {
    let folder = UUID(100)
    let other = UUID(101)
    func rule(_ n: Int, pattern: String = "^a/orders/[^/?#]+$", method: String = "GET", on: Bool) -> MapLocalRule {
      MapLocalRule(
        id: UUID(n),
        isEnabled: on,
        name: "rule \(n)",
        matchPattern: pattern,
        matchMethod: method,
        matchMode: .regex,
        responseSource: .inlineBody,
        responseBody: "",
      )
    }
    let rules = [
      rule(1, on: false),
      rule(2, on: true),
      rule(3, method: "get", on: true),
      rule(4, method: "DELETE", on: true),
      rule(5, pattern: "^a/orders$", on: true),
      rule(6, on: true),
    ]
    var state = RulesFeature.State()
    state.snapshot = RulesSnapshot(
      mapLocal: rules,
      tree: RuleTree(
        folders: [.init(id: folder, name: "GET /orders/{id}", sortOrder: 0), .init(id: other, name: "Mine", sortOrder: 1)],
        rules: (1 ... 5).map { RuleTree.Rule(id: UUID($0), kind: .mapLocal, folderID: folder, sortOrder: $0) }
          + [RuleTree.Rule(id: UUID(6), kind: .mapLocal, folderID: other, sortOrder: 0)],
      ),
    )
    let replaced = LockIsolated<[MapLocalRule]>([])
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.rules.setRuleEnabled = { [snapshot = state.snapshot] id, isEnabled, _ in
        var rules = snapshot
        _ = rules.setRuleEnabled(id, isEnabled)
        let written = rules.mapLocal
        replaced.setValue(written)
      }
    }

    await store.send(.ruleSwitchTapped(UUID(1)))
    await store.finish()

    let enabled = replaced.value.filter(\.isEnabled).map(\.id)
    #expect(enabled == [UUID(1), UUID(4), UUID(5), UUID(6)])

    await store.send(.ruleSwitchTapped(UUID(2)))
    await store.finish()
    #expect(replaced.value.filter(\.isEnabled).map(\.id) == [UUID(3), UUID(4), UUID(5), UUID(6)])
  }
}
