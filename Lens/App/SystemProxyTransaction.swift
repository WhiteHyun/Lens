import Foundation

nonisolated struct SystemProxyOperationFence: Sendable {
  private let predicate: @Sendable () -> Bool

  init(_ predicate: @escaping @Sendable () -> Bool) {
    self.predicate = predicate
  }

  func callAsFunction() -> Bool {
    predicate()
  }

  static let alwaysCurrent = Self { true }
}

nonisolated struct SystemProxyEndpointSnapshot: Codable, Equatable, Sendable {
  var isEnabled: Bool
  var host: String
  var port: Int
  var isAuthenticated: Bool? = nil
}

nonisolated struct SystemProxyServiceSnapshot: Codable, Equatable, Sendable {
  var service: String
  var web: SystemProxyEndpointSnapshot
  var secureWeb: SystemProxyEndpointSnapshot
  var bypassDomains: [String]
}

nonisolated struct SystemProxyOwnershipRecord: Codable, Equatable, Sendable {
  var schemaVersion = 3
  var host: String
  var port: Int
  var appPID: Int32
  var appLaunchTime: TimeInterval? = nil
  var services: [SystemProxyServiceSnapshot]
  var ownedBypassDomains: [String]? = nil
}

nonisolated struct SystemProxyFailure: Error, Equatable, LocalizedError, Sendable {
  enum Stage: String, Equatable, Sendable {
    case installHelper
    case connect
    case helperHealthCheck
    case helperCommunication
    case waitForHelper
    case liveOwner
    case listServices
    case snapshot
    case persistOwnership
    case setWebProxy
    case enableWebProxy
    case setSecureWebProxy
    case enableSecureWebProxy
    case setBypassDomains
    case startProcessWatcher
    case restore
    case stopProcessWatcher
    case disableLegacyProxy
    case clearOwnership
  }

  struct RecoveryFailure: Error, Equatable, Sendable {
    var service: String?
    var operation: String
    var message: String
  }

  var stage: Stage
  var service: String?
  var message: String
  var recoveryFailures: [RecoveryFailure] = []

  var requiresRecovery: Bool {
    [.restore, .stopProcessWatcher, .disableLegacyProxy, .clearOwnership].contains(stage)
      || !recoveryFailures.isEmpty
  }

  var errorDescription: String? {
    let serviceDescription = service.map { " for \($0)" } ?? ""
    guard !recoveryFailures.isEmpty else {
      return "System proxy \(stage.rawValue) failed\(serviceDescription): \(message)"
    }
    return "System proxy \(stage.rawValue) failed\(serviceDescription): \(message). "
      + "Recovery also failed for \(recoveryFailures.count) operation(s)."
  }
}

nonisolated protocol SystemProxyClient: Sendable {
  func healthCheck() throws
  func networkServices(usingLegacySelector: Bool) throws -> [String]
  func webProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot
  func secureWebProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot
  func proxyBypassDomains(for service: String) throws -> [String]
  func restoreProxyConfiguration(_ snapshot: SystemProxyServiceSnapshot) throws
  func setWebProxy(service: String, host: String, port: Int) throws
  func setSecureWebProxy(service: String, host: String, port: Int) throws
  func setWebProxyState(service: String, enabled: Bool) throws
  func setSecureWebProxyState(service: String, enabled: Bool) throws
  func setProxyBypassDomains(service: String, domains: [String]) throws
  func startWatchingProcess(pid: Int32, proxyHost: String, proxyPort: Int) throws
  func stopWatchingProcess() throws
  func finishOperation()
  func invalidate()
}

extension SystemProxyClient {
  nonisolated func healthCheck() throws {
  }

  nonisolated func finishOperation() {
  }
}

nonisolated protocol SystemProxyOwnershipStoring: Sendable {
  func load() throws -> SystemProxyOwnershipRecord?
  func save(_ record: SystemProxyOwnershipRecord) throws
  func clear() throws
}

// swiftlint:disable:next no_unchecked_sendable
final nonisolated class SerializedSystemProxyOwnershipStore: SystemProxyOwnershipStoring, @unchecked Sendable {
  private let base: any SystemProxyOwnershipStoring
  private let lock: NSLock = .init()

  init(base: any SystemProxyOwnershipStoring) {
    self.base = base
  }

  func load() throws -> SystemProxyOwnershipRecord? {
    try lock.withLock { try base.load() }
  }

  func save(_ record: SystemProxyOwnershipRecord) throws {
    try lock.withLock { try base.save(record) }
  }

  func clear() throws {
    try lock.withLock { try base.clear() }
  }

  func loadIfAvailable() -> Result<SystemProxyOwnershipRecord?, any Error>? {
    guard lock.try() else { return nil }
    defer { lock.unlock() }
    return Result { try base.load() }
  }
}

nonisolated struct FileSystemProxyOwnershipStore: SystemProxyOwnershipStoring, Sendable {
  let fileURL: URL

  static func live() -> Self {
    let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return Self(
      fileURL: applicationSupport
        .appending(path: "com.whitehyun.Lens", directoryHint: .isDirectory)
        .appending(path: "system-proxy-ownership.json", directoryHint: .notDirectory)
    )
  }

  func load() throws -> SystemProxyOwnershipRecord? {
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
    return try JSONDecoder().decode(SystemProxyOwnershipRecord.self, from: Data(contentsOf: fileURL))
  }

  func save(_ record: SystemProxyOwnershipRecord) throws {
    try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(record).write(to: fileURL, options: .atomic)
  }

  func clear() throws {
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
    try FileManager.default.removeItem(at: fileURL)
  }
}

nonisolated enum SystemProxyTransaction {
  static func enable(
    client: any SystemProxyClient,
    ownershipStore: any SystemProxyOwnershipStoring,
    host: String,
    port: Int,
    bypassDomains: [String],
    appPID: Int32,
    appLaunchTime: TimeInterval? = nil,
    isCurrent: SystemProxyOperationFence = .alwaysCurrent,
  ) -> Result<SystemProxyOwnershipRecord, SystemProxyFailure> {
    guard isCurrent() else { return .failure(supersededFailure()) }
    let services: [String]
    do {
      services = try client.networkServices(usingLegacySelector: false)
    } catch {
      return .failure(failure(stage: .listServices, error: error))
    }
    guard !services.isEmpty else {
      return .failure(SystemProxyFailure(stage: .listServices, message: "No network services found"))
    }
    let record: SystemProxyOwnershipRecord
    do {
      guard isCurrent() else { return .failure(supersededFailure()) }
      if let existingRecord = try ownershipStore.load() {
        if existingRecord.host == host, existingRecord.port == port {
          var snapshots = existingRecord.services
          let snapshottedServices = Set(snapshots.map(\.service))
          for service in services where !snapshottedServices.contains(service) {
            guard isCurrent() else { return .failure(supersededFailure(service: service)) }
            do {
              let current = try snapshot(service, client: client, usingLegacySelectors: false)
              let ownsWeb = owns(current.web, record: existingRecord)
              let ownsSecureWeb = owns(current.secureWeb, record: existingRecord)
              let ownsBypass = current.bypassDomains == existingRecord.ownedBypassDomains
              guard !(ownsWeb && ownsSecureWeb && ownsBypass) else { continue }
              guard !ownsWeb, !ownsSecureWeb, !ownsBypass else {
                return .failure(.init(stage: .snapshot, service: service, message: "Mixed proxy ownership"))
              }
              snapshots.append(current)
            } catch { return .failure(failure(stage: .snapshot, service: service, error: error)) }
          }
          record = .init(
            host: host,
            port: port,
            appPID: appPID,
            appLaunchTime: appLaunchTime,
            services: snapshots,
            ownedBypassDomains: existingRecord.ownedBypassDomains ?? bypassDomains,
          )
        } else {
          switch restoreOwnedProxy(
            client: client,
            ownershipStore: ownershipStore,
            record: existingRecord,
            isCurrent: isCurrent,
          ) {
          case .success:
            return enable(
              client: client,
              ownershipStore: ownershipStore,
              host: host,
              port: port,
              bypassDomains: bypassDomains,
              appPID: appPID,
              appLaunchTime: appLaunchTime,
              isCurrent: isCurrent,
            )

          case let .failure(failure):
            return .failure(failure)
          }
        }
      } else {
        var snapshots = [SystemProxyServiceSnapshot]()
        for service in services {
          guard isCurrent() else { return .failure(supersededFailure(service: service)) }
          do { try snapshots.append(snapshot(service, client: client, usingLegacySelectors: false)) }
          catch { return .failure(failure(stage: .snapshot, service: service, error: error)) }
        }
        record = .init(
          host: host,
          port: port,
          appPID: appPID,
          appLaunchTime: appLaunchTime,
          services: snapshots,
          ownedBypassDomains: bypassDomains,
        )
      }
      if
        let authenticatedService = record.services.first(where: {
          $0.web.isAuthenticated == true || $0.secureWeb.isAuthenticated == true
        })?.service {
        return .failure(SystemProxyFailure(
          stage: .snapshot,
          service: authenticatedService,
          message: "Authenticated proxy credentials cannot be read and restored safely",
        ))
      }
      guard isCurrent() else { return .failure(supersededFailure()) }
      try ownershipStore.save(record)
      guard isCurrent() else { return .failure(supersededFailure()) }
    } catch {
      return .failure(failure(stage: .persistOwnership, error: error))
    }
    guard isCurrent() else { return .failure(supersededFailure()) }
    do {
      try client.startWatchingProcess(pid: appPID, proxyHost: host, proxyPort: port)
    } catch {
      return failAndRestore(
        failure(stage: .startProcessWatcher, error: error),
        client: client,
        ownershipStore: ownershipStore,
        record: record,
        isCurrent: isCurrent,
      )
    }
    guard isCurrent() else { return .failure(supersededFailure()) }
    let appliedBypassDomains = record.ownedBypassDomains ?? bypassDomains
    for service in services {
      let operations: [(SystemProxyFailure.Stage, () throws -> Void)] = [
        (.setWebProxy, { try client.setWebProxy(service: service, host: host, port: port) }),
        (.enableWebProxy, { try client.setWebProxyState(service: service, enabled: true) }),
        (.setSecureWebProxy, { try client.setSecureWebProxy(service: service, host: host, port: port) }),
        (.enableSecureWebProxy, { try client.setSecureWebProxyState(service: service, enabled: true) }),
        (.setBypassDomains, { try client.setProxyBypassDomains(service: service, domains: appliedBypassDomains) }),
      ]
      for (stage, operation) in operations {
        guard isCurrent() else { return .failure(supersededFailure(service: service)) }
        if let failure = attempt(stage, service: service, operation) {
          return failAndRestore(
            failure,
            client: client,
            ownershipStore: ownershipStore,
            record: record,
            isCurrent: isCurrent,
          )
        }
        guard isCurrent() else { return .failure(supersededFailure(service: service)) }
      }
    }
    return .success(record)
  }

  static func disable(
    client: any SystemProxyClient,
    ownershipStore: any SystemProxyOwnershipStoring,
    isCurrent: SystemProxyOperationFence = .alwaysCurrent,
  ) -> Result<Void, SystemProxyFailure> {
    do {
      guard isCurrent() else { return .failure(supersededFailure()) }
      if let record = try ownershipStore.load() {
        return restoreOwnedProxy(
          client: client,
          ownershipStore: ownershipStore,
          record: record,
          isCurrent: isCurrent,
        )
      }
    } catch {
      return .failure(failure(stage: .restore, error: error))
    }
    return .success(())
  }

  static func recoverOwnedProxy(
    client: any SystemProxyClient,
    ownershipStore: any SystemProxyOwnershipStoring,
    isCurrent: SystemProxyOperationFence = .alwaysCurrent,
  ) -> Result<Bool, SystemProxyFailure> {
    do {
      guard isCurrent() else { return .failure(supersededFailure()) }
      guard let record = try ownershipStore.load() else { return .success(false) }
      return restoreOwnedProxy(
        client: client,
        ownershipStore: ownershipStore,
        record: record,
        isCurrent: isCurrent,
      ).map { true }
    } catch {
      return .failure(failure(stage: .restore, error: error))
    }
  }

  private static func restoreOwnedProxy(
    client: any SystemProxyClient,
    ownershipStore: any SystemProxyOwnershipStoring,
    record: SystemProxyOwnershipRecord,
    isCurrent: SystemProxyOperationFence,
  ) -> Result<Void, SystemProxyFailure> {
    guard isCurrent() else { return .failure(supersededFailure()) }
    let recoveryFailures = restoreSnapshots(
      record.services,
      ownedBy: record,
      client: client,
      isCurrent: isCurrent,
    )
    guard recoveryFailures.isEmpty else {
      return .failure(SystemProxyFailure(
        stage: .restore,
        message: "Could not restore the previous network proxy settings",
        recoveryFailures: recoveryFailures,
      ))
    }
    guard isCurrent() else { return .failure(supersededFailure()) }
    do {
      try client.stopWatchingProcess()
    } catch {
      return .failure(failure(stage: .stopProcessWatcher, error: error))
    }
    guard isCurrent() else { return .failure(supersededFailure()) }
    do {
      try ownershipStore.clear()
    } catch {
      return .failure(failure(stage: .clearOwnership, error: error))
    }
    guard isCurrent() else { return .failure(supersededFailure()) }
    return .success(())
  }

  private static func failAndRestore(
    _ originalFailure: SystemProxyFailure,
    client: any SystemProxyClient,
    ownershipStore: any SystemProxyOwnershipStoring,
    record: SystemProxyOwnershipRecord,
    isCurrent: SystemProxyOperationFence,
  ) -> Result<SystemProxyOwnershipRecord, SystemProxyFailure> {
    guard isCurrent() else { return .failure(supersededFailure()) }
    var failure = originalFailure
    failure.recoveryFailures += restoreSnapshots(
      record.services,
      client: client,
      isCurrent: isCurrent,
    )
    if failure.recoveryFailures.isEmpty {
      guard isCurrent() else { return .failure(supersededFailure()) }
      do {
        try client.stopWatchingProcess()
      } catch {
        failure.recoveryFailures.append(.init(
          service: nil,
          operation: SystemProxyFailure.Stage.stopProcessWatcher.rawValue,
          message: error.localizedDescription,
        ))
      }
      if !isCurrent() {
        return .failure(supersededFailure())
      }
    }
    if failure.recoveryFailures.isEmpty {
      guard isCurrent() else { return .failure(supersededFailure()) }
      do {
        try ownershipStore.clear()
      } catch {
        failure.recoveryFailures.append(.init(
          service: nil,
          operation: SystemProxyFailure.Stage.clearOwnership.rawValue,
          message: error.localizedDescription,
        ))
      }
      if !isCurrent() {
        return .failure(supersededFailure())
      }
    }
    return .failure(failure)
  }

  private static func restoreSnapshots(
    _ snapshots: [SystemProxyServiceSnapshot],
    ownedBy record: SystemProxyOwnershipRecord? = nil,
    client: any SystemProxyClient,
    isCurrent: SystemProxyOperationFence,
  ) -> [SystemProxyFailure.RecoveryFailure] {
    guard isCurrent() else { return [supersededRecoveryFailure()] }
    let availableServices: Set<String>
    do { availableServices = try Set(client.networkServices(usingLegacySelector: false)) }
    catch {
      return [.init(service: nil, operation: "listServicesDuringRestore", message: error.localizedDescription)]
    }
    guard let record else {
      return snapshots.reversed().compactMap { snapshot in
        guard isCurrent() else { return supersededRecoveryFailure(service: snapshot.service) }
        guard availableServices.contains(snapshot.service) else { return nil }
        return restore(snapshot, client: client)
      }
    }
    let originals = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.service, $0) })
    return availableServices.sorted().compactMap { service in
      guard isCurrent() else { return supersededRecoveryFailure(service: service) }
      do {
        let current = try snapshot(service, client: client, usingLegacySelectors: false)
        let ownsWeb = owns(current.web, record: record)
        let ownsSecureWeb = owns(current.secureWeb, record: record)
        let ownsBypass = current.bypassDomains == record.ownedBypassDomains
        guard ownsWeb || ownsSecureWeb || ownsBypass else { return nil }
        var target = current
        if let original = originals[service] {
          if ownsWeb {
            target.web = original.web
          }
          if ownsSecureWeb {
            target.secureWeb = original.secureWeb
          }
          if ownsBypass {
            target.bypassDomains = original.bypassDomains
          }
        } else {
          if ownsWeb {
            target.web.isEnabled = false
          }
          if ownsSecureWeb {
            target.secureWeb.isEnabled = false
          }
        }
        guard isCurrent() else { return supersededRecoveryFailure(service: service) }
        try client.restoreProxyConfiguration(target)
        guard isCurrent() else { return supersededRecoveryFailure(service: service) }
        if originals[service] == nil, ownsBypass {
          return .init(
            service: service,
            operation: "restoreProxyBypassDomains",
            message: "The original bypass domains cannot be matched after the network service was renamed",
          )
        }
        return nil
      } catch {
        return .init(
          service: service,
          operation: "restoreProxyConfiguration",
          message: error.localizedDescription,
        )
      }
    }
  }

  private static func attempt(_ stage: SystemProxyFailure.Stage, service: String, _ operation: () throws -> Void)
    -> SystemProxyFailure? {
    do {
      try operation()
      return nil
    } catch {
      return failure(stage: stage, service: service, error: error)
    }
  }

  private static func snapshot(
    _ service: String,
    client: any SystemProxyClient,
    usingLegacySelectors: Bool,
  ) throws -> SystemProxyServiceSnapshot {
    try .init(
      service: service,
      web: client.webProxyState(for: service, usingLegacySelector: usingLegacySelectors),
      secureWeb: client.secureWebProxyState(for: service, usingLegacySelector: usingLegacySelectors),
      bypassDomains: client.proxyBypassDomains(for: service),
    )
  }

  private static func owns(_ endpoint: SystemProxyEndpointSnapshot, record: SystemProxyOwnershipRecord) -> Bool {
    endpoint.host == record.host && endpoint.port == record.port
  }

  private static func restore(
    _ snapshot: SystemProxyServiceSnapshot,
    client: any SystemProxyClient,
  ) -> SystemProxyFailure.RecoveryFailure? {
    do {
      try client.restoreProxyConfiguration(snapshot)
      return nil
    } catch {
      return .init(
        service: snapshot.service,
        operation: "restoreProxyConfiguration",
        message: error.localizedDescription,
      )
    }
  }

  private static func failure(stage: SystemProxyFailure.Stage, service: String? = nil, error: any Error)
    -> SystemProxyFailure {
    SystemProxyFailure(stage: stage, service: service, message: error.localizedDescription)
  }

  private static func supersededFailure(service: String? = nil) -> SystemProxyFailure {
    SystemProxyFailure(
      stage: .helperCommunication,
      service: service,
      message: "The system proxy operation was superseded after its helper call timed out",
    )
  }

  private static func supersededRecoveryFailure(
    service: String? = nil
  ) -> SystemProxyFailure.RecoveryFailure {
    .init(
      service: service,
      operation: "operationSuperseded",
      message: "The system proxy operation was superseded after its helper call timed out",
    )
  }
}
