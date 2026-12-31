import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import WorkspaceStoreClient

@MainActor
public final class TrafficVariableUpdater {
  public nonisolated struct Target: Equatable, Sendable {
    public var source: TrafficVariableSource
    public var current: TrafficVariableUpdate.Current?

    public init(source: TrafficVariableSource, current: TrafficVariableUpdate.Current?) {
      self.source = source
      self.current = current
    }
  }

  private let bodies: @MainActor (UUID) async -> TrafficBodies?
  private let write: @MainActor (TrafficVariableUpdateWrite) async -> Bool
  private let newID: @MainActor () -> UUID
  private var targets: [Target] = []
  private var work: Task<Void, Never>?

  public init(
    bodies: @escaping @MainActor (UUID) async -> TrafficBodies?,
    write: @escaping @MainActor (TrafficVariableUpdateWrite) async -> Bool,
    newID: @escaping @MainActor () -> UUID = { UUID() },
  ) {
    self.bodies = bodies
    self.write = write
    self.newID = newID
  }

  public func setTargets(_ targets: [Target], rows: @MainActor () -> [TrafficRow]) {
    let changed = self.targets.map(\.source) != targets.map(\.source)
    self.targets = targets
    if changed, !targets.isEmpty {
      sweep(rows())
    }
  }

  public func rowsChanged(_ rows: [TrafficRow]) {
    guard !targets.isEmpty else { return }
    let ended = rows.filter { $0.completionTime != nil }
    guard !ended.isEmpty else { return }
    enqueue { [weak self] in
      for row in ended {
        for id in self?.targets.map(\.source.id) ?? [] {
          _ = await self?.read(row, for: id)
        }
      }
    }
  }

  public func sweep(_ rows: [TrafficRow]) {
    guard !targets.isEmpty, !rows.isEmpty else { return }
    enqueue { [weak self] in
      for id in self?.targets.map(\.source.id) ?? [] {
        guard let target = self?.targets.first(where: { $0.source.id == id }) else { continue }
        let ordered = TrafficVariableUpdate.sweepOrder(
          of: rows,
          for: target.source,
          after: target.current?.referenceTime,
        ) { CapturedExchange($0) }
        for row in ordered {
          guard let decision = await self?.read(row, for: id), decision == .notFound else { break }
        }
      }
    }
  }

  public func idle() async {
    await work?.value
  }

  private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
    let previous = work
    work = Task {
      await previous?.value
      await operation()
    }
  }

  private func read(_ row: TrafficRow, for sourceID: UUID) async -> TrafficVariableUpdate.Decision {
    guard var target = targets.first(where: { $0.source.id == sourceID }) else { return .notFound }
    var exchange = CapturedExchange(row)
    guard TrafficVariableUpdate.readable(exchange, by: target.source, after: target.current?.referenceTime)
    else { return .notFound }
    if target.source.kind.readsBody {
      guard let bodies = await bodies(row.id) else { return .notFound }
      exchange = CapturedExchange(bodies)
      guard let latest = targets.first(where: { $0.source.id == sourceID }) else { return .notFound }
      target = latest
    }
    let decision = TrafficVariableUpdate.decision(for: target.source, exchange: exchange, current: target.current)
    guard case let .set(value, completedAt) = decision else { return decision }
    let written = await write(TrafficVariableUpdateWrite(
      sourceID: sourceID,
      value: value,
      completedAt: completedAt,
      newID: newID(),
    ))
    if written, let index = targets.firstIndex(where: { $0.source.id == sourceID }) {
      targets[index].current = .init(value: value, referenceTime: completedAt)
    }
    return decision
  }
}

extension TrafficVariableUpdater {
  public func follow(
    spaceID: UUID,
    database: any DatabaseReader,
    rows: @escaping @MainActor () -> [TrafficRow],
  ) async {
    let targets = Fetch(wrappedValue: [], TargetsRequest(spaceID: spaceID), database: database)
    guard await (try? targets.load()) != nil else { return }
    for await value in targets.latestValues {
      guard !Task.isCancelled else { return }
      setTargets(value, rows: rows)
    }
  }

  public func stop() {
    targets = []
  }
}

struct TargetsRequest: FetchKeyRequest {
  private struct Slot: Hashable {
    let name: String
    let environmentID: UUID?
  }

  let spaceID: UUID

  func fetch(_ db: Database) throws -> [TrafficVariableUpdater.Target] {
    let variables = try Dictionary(
      RequestVariableStore.allVariables(inSpace: spaceID, db: db).map {
        (Slot(name: $0.name, environmentID: $0.environmentId), $0)
      },
      uniquingKeysWith: { first, _ in first },
    )
    return try TrafficVariableSourceStore.sources(inSpace: spaceID, db: db)
      .filter(\.isOn)
      .map { listed in
        let slot = Slot(name: listed.source.variable, environmentID: listed.source.environmentID)
        return TrafficVariableUpdater.Target(
          source: listed.source,
          current: variables[slot].map { .init(value: $0.value, referenceTime: $0.updatedAtTimeInterval) },
        )
      }
  }
}
