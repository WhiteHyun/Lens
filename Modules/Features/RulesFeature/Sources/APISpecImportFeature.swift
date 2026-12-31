import APISpecKit
import ComposableArchitecture
import Foundation
import ModelCodeKit
import ProxyConfigClient
import ProxyEngine
import RulesClient

@Reducer
public struct APISpecImportFeature {
  @ObservableState
  public struct State: Equatable {
    public let spec: APISpec
    public let spaceID: UUID
    let existingRules: [MapLocalRule]
    let ledger: APISpecLedger.Entry?
    let lineage: ScenarioRules.Lineage
    let replacementSeed: UUID?
    let existingFolderIDs: Set<UUID>
    var newFolderIDs: [UUID] = []
    public var inspectedHosts: [String]
    public var isInspectionEnabled: Bool
    let existingSchemas: [UUID: ModelSchema]
    private var differingSchemaIDs: Set<UUID> = []

    public private(set) var selectedServers: Set<String>
    public private(set) var plan: APISpecImportPlan
    public private(set) var selection: Set<UUID>
    private var overrides: [UUID: Bool] = [:]
    public var collapsedGroups: Set<UUID> = []
    public var addsInspectedHosts = true
    public var isApplying = false
    public var progress: APISpecImportProgress?
    public var failure: String?

    public init(
      spec: APISpec,
      spaceID: UUID,
      existingRules: [MapLocalRule],
      ledger: APISpecLedger.Entry?,
      lineage: ScenarioRules.Lineage = .legacy,
      replacementSeed: UUID? = nil,
      existingFolderIDs: Set<UUID> = [],
      inspectedHosts: [String],
      isInspectionEnabled: Bool,
      existingSchemas: [UUID: ModelSchema] = [:],
    ) {
      self.spec = spec
      self.spaceID = spaceID
      self.existingRules = existingRules
      self.ledger = ledger
      self.lineage = lineage
      self.replacementSeed = replacementSeed
      self.existingFolderIDs = existingFolderIDs
      self.inspectedHosts = inspectedHosts
      self.isInspectionEnabled = isInspectionEnabled
      self.existingSchemas = existingSchemas

      let known = Set(spec.servers.map(\.url))
      let remembered = Set(ledger?.servers ?? []).intersection(known)
      let servers = remembered.isEmpty ? known : remembered
      let plan = Self.plan(
        spec,
        spaceID: spaceID,
        servers: servers,
        existingRules: existingRules,
        ledger: ledger,
        lineage: lineage,
        replacementSeed: replacementSeed,
        existingFolderIDs: existingFolderIDs,
      )
      selectedServers = servers
      self.plan = plan
      differingSchemaIDs = plan.schemaDifferences(from: existingSchemas)
      selection = plan.defaultSelection
      if plan.count(.unchanged) > 0 {
        collapsedGroups = Set(plan.groups.filter { $0.rows.allSatisfy { $0.change == .unchanged } }.map(\.id))
      }
    }

    private static func plan(
      _ spec: APISpec,
      spaceID: UUID,
      servers: Set<String>,
      existingRules: [MapLocalRule],
      ledger: APISpecLedger.Entry?,
      lineage: ScenarioRules.Lineage,
      replacementSeed: UUID?,
      existingFolderIDs: Set<UUID>,
    ) -> APISpecImportPlan {
      APISpecImportPlan(
        spec: spec,
        spaceID: spaceID,
        servers: spec.servers.filter { servers.contains($0.url) },
        existingRules: existingRules,
        ledger: ledger,
        lineage: lineage,
        existingFolderIDs: existingFolderIDs,
        replacementSeed: replacementSeed,
      )
    }

    private mutating func replan() {
      plan = Self.plan(
        spec,
        spaceID: spaceID,
        servers: selectedServers,
        existingRules: existingRules,
        ledger: ledger,
        lineage: lineage,
        replacementSeed: replacementSeed,
        existingFolderIDs: existingFolderIDs,
      )
      differingSchemaIDs = plan.schemaDifferences(from: existingSchemas)
      var selection = plan.defaultSelection
      for row in plan.rows where row.isSelectable {
        switch overrides[row.id] {
        case true?: selection.insert(row.id)
        case false?: selection.remove(row.id)
        case nil: break
        }
      }
      self.selection = selection
    }

    public subscript(isServerOn url: String) -> Bool {
      get { selectedServers.contains(url) }
      set {
        guard newValue != selectedServers.contains(url) else { return }
        if newValue {
          selectedServers.insert(url)
        } else {
          selectedServers.remove(url)
        }
        replan()
      }
    }

    public subscript(isRowOn id: UUID) -> Bool {
      get { selection.contains(id) }
      set { set([id], isOn: newValue) }
    }

    public subscript(isGroupOn id: UUID) -> Bool {
      get {
        let rows = selectableRows(inGroup: id)
        return !rows.isEmpty && rows.allSatisfy(selection.contains)
      }
      set { set(selectableRows(inGroup: id), isOn: newValue) }
    }

    private mutating func set(_ ids: [UUID], isOn: Bool) {
      for id in ids {
        overrides[id] = isOn
        if isOn {
          selection.insert(id)
        } else {
          selection.remove(id)
        }
      }
    }

    fileprivate mutating func setAll(isOn: Bool) {
      set(plan.rows.filter(\.isSelectable).map(\.id), isOn: isOn)
    }

    private func selectableRows(inGroup id: UUID) -> [UUID] {
      plan.groups.first { $0.id == id }?.rows.filter(\.isSelectable).map(\.id) ?? []
    }

    public func tickedCount(inGroup id: UUID) -> (ticked: Int, total: Int) {
      let rows = selectableRows(inGroup: id)
      return (rows.count { selection.contains($0) }, rows.count)
    }

    public var selectableCount: Int {
      plan.rows.count(where: \.isSelectable)
    }

    public var tickedCount: Int {
      plan.rows.count { $0.isSelectable && selection.contains($0.id) }
    }

    public var uninspectedHosts: [String] {
      var hosts = [String]()
      for server in plan.servers {
        guard let host = server.hostName.flatMap(InspectedHosts.normalized), !hosts.contains(host) else { continue }
        if !InspectedHosts.matches(host, patterns: inspectedHosts) {
          hosts.append(host)
        }
      }
      return hosts
    }

    public func isInspected(_ server: APISpec.Server) -> Bool {
      guard let host = server.hostName.flatMap(InspectedHosts.normalized) else { return true }
      return InspectedHosts.matches(host, patterns: inspectedHosts)
    }

    public var needsServer: Bool {
      !spec.servers.isEmpty && selectedServers.isEmpty
    }

    var hostsToInspect: [String] {
      addsInspectedHosts ? uninspectedHosts : []
    }

    var schemaChanges: [UUID: ModelSchema?] {
      plan.schemaChanges(selected: selection, differing: differingSchemaIDs)
    }

    public var schemaOnlyCount: Int {
      let changed = Set(plan.rows.filter { $0.isSelectable && selection.contains($0.id) }.map(\.id))
      return schemaChanges.count { !changed.contains($0.key) && $0.value != nil }
    }

    public var canImport: Bool {
      !isApplying && !needsServer && (tickedCount > 0 || !hostsToInspect.isEmpty || !schemaChanges.isEmpty)
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case groupDisclosureTapped(UUID)
    case selectAllTapped
    case selectNoneTapped
    case cancelTapped
    case importTapped
    case progressed(APISpecImportProgress)
    case applied(failure: String?)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable {
      case cancelled
      case imported(folderID: UUID, newFolderIDs: [UUID])
    }
  }

  @Dependency(\.defaultAppStorage) var defaults
  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.rules) var rules

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .groupDisclosureTapped(id):
        if state.collapsedGroups.remove(id) == nil {
          state.collapsedGroups.insert(id)
        }
        return .none

      case .selectAllTapped:
        state.setAll(isOn: true)
        return .none

      case .selectNoneTapped:
        state.setAll(isOn: false)
        return .none

      case .cancelTapped:
        guard !state.isApplying else { return .none }
        return .send(.delegate(.cancelled))

      case .importTapped:
        guard state.canImport else { return .none }
        state.isApplying = true
        state.progress = nil
        state.failure = nil
        var planned = state.plan.changes(selected: state.selection)
        planned.schemas = state.schemaChanges
        let changes = planned
        state.newFolderIDs = changes.folders
          .filter { !state.existingFolderIDs.contains($0.id) }
          .map(\.id)
        let hosts = state.hostsToInspect
        let spaceID = state.spaceID
        return .run { [rules, proxyConfig] send in
          let failure = await rules.applySpecImport(changes, spaceID) { progress in
            await send(.progressed(progress))
          }
          if let failure {
            await send(.applied(failure: failure))
            return
          }
          if !hosts.isEmpty {
            await MainActor.run {
              var configuration = proxyConfig.load()
              configuration.inspect(hosts)
              proxyConfig.save(configuration)
            }
          }
          await send(.applied(failure: nil))
        }

      case let .progressed(progress):
        guard state.isApplying else { return .none }
        state.progress = progress
        return .none

      case let .applied(failure):
        state.isApplying = false
        state.progress = nil
        if let failure {
          state.failure = failure
          return .none
        }
        var ledger = APISpecLedgerStore.load(spaceID: state.spaceID, from: defaults)
        ledger.specs[state.plan.ledgerKey] = state.plan.ledgerEntry(selected: state.selection)
        APISpecLedgerStore.save(ledger, spaceID: state.spaceID, to: defaults)
        return .send(.delegate(.imported(folderID: state.plan.specFolderID, newFolderIDs: state.newFolderIDs)))

      case .delegate:
        return .none
      }
    }
  }
}

enum APISpecLedgerStore {
  static func key(_ spaceID: UUID) -> String {
    "rules.apiSpecImports.\(spaceID.uuidString)"
  }

  static func load(spaceID: UUID, from defaults: UserDefaults) -> APISpecLedger {
    guard
      let data = defaults.data(forKey: key(spaceID)),
      let ledger = try? JSONDecoder().decode(APISpecLedger.self, from: data)
    else { return APISpecLedger() }
    return ledger
  }

  static func save(_ ledger: APISpecLedger, spaceID: UUID, to defaults: UserDefaults) {
    guard let data = try? JSONEncoder().encode(ledger) else { return }
    defaults.set(data, forKey: key(spaceID))
  }
}
