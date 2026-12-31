import CloudKit
import CryptoKit
import Dependencies
import Foundation
import LensFoundation
import ProxyEngine
import Security
import SQLiteData
import StructuredQueries

@Table
public struct ConfigurationRecord: Identifiable, Equatable, Sendable {
  public let id: Int
  public var activeSpaceId: UUID
  public var port: Int
  public var bindAddress: String
  public var mitmEnabled: Bool
  public var maxBodyCaptureSize: Int
  public var inspectedHostsData: Data
  public var maxPortRetries: Int

  public init(from config: ProxyConfiguration, activeSpaceId: UUID = Space.defaultID) {
    id = 1
    self.activeSpaceId = activeSpaceId
    port = config.port
    bindAddress = config.bindAddress
    mitmEnabled = config.mitmEnabled
    maxBodyCaptureSize = config.maxBodyCaptureSize
    inspectedHostsData = (try? JSONEncoder().encode(config.inspectedHosts)) ?? Data()
    maxPortRetries = config.maxPortRetries
  }

  public func toProxyConfiguration() -> ProxyConfiguration {
    ProxyConfiguration(
      port: port,
      bindAddress: bindAddress,
      mitmEnabled: mitmEnabled,
      maxBodyCaptureSize: maxBodyCaptureSize,
      inspectedHosts: (try? JSONDecoder().decode([String].self, from: inspectedHostsData)) ?? [],
      maxPortRetries: maxPortRetries,
    )
  }

  public mutating func update(from config: ProxyConfiguration) {
    port = config.port
    bindAddress = config.bindAddress
    mitmEnabled = config.mitmEnabled
    maxBodyCaptureSize = config.maxBodyCaptureSize
    inspectedHostsData = (try? JSONEncoder().encode(config.inspectedHosts)) ?? Data()
    maxPortRetries = config.maxPortRetries
  }
}

@Table
public nonisolated struct SpaceRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var name: String
  public var colorHex: String
  public var sortOrder: Int
  public var createdAtTimeInterval: Double
  public var isShared: Bool

  public init(from space: Space) {
    id = space.id
    name = space.name
    colorHex = space.colorHex
    sortOrder = space.sortOrder
    createdAtTimeInterval = space.createdAt.timeIntervalSinceReferenceDate
    isShared = space.isShared
  }

  public func toSpace() -> Space {
    Space(
      id: id,
      name: name,
      colorHex: colorHex,
      sortOrder: sortOrder,
      createdAt: Date(timeIntervalSinceReferenceDate: createdAtTimeInterval),
      isShared: isShared,
    )
  }
}

@Table
public nonisolated struct SpacePreferenceRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var sortOrder: Int

  public init(spaceId: UUID, sortOrder: Int) {
    id = spaceId
    self.spaceId = spaceId
    self.sortOrder = sortOrder
  }
}

@Table
public nonisolated struct LocalSpaceProvenanceRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID

  public init(id: UUID) {
    self.id = id
  }
}

@Table
public nonisolated struct WorkspaceSharingMigrationRecord: Identifiable, Equatable, Sendable {
  public static let singletonID = 1
  public static let currentVersion = 1

  public let id: Int
  public var version: Int
  public var stateRawValue: String

  public init(
    id: Int,
    version: Int,
    stateRawValue: String,
  ) {
    self.id = id
    self.version = version
    self.stateRawValue = stateRawValue
  }
}

@Table
public nonisolated struct LegacyMutedHostCleanupRecord: Identifiable, Equatable, Sendable {
  public let id: String
  public var recordName: String
  public var zoneName: String
  public var ownerName: String

  public init(recordName: String, zoneName: String, ownerName: String) {
    id = Data("\(recordName)\u{0}\(zoneName)\u{0}\(ownerName)".utf8).base64EncodedString()
    self.recordName = recordName
    self.zoneName = zoneName
    self.ownerName = ownerName
  }
}

@Table
public nonisolated struct SpaceThemeRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var themeData: Data

  public init(
    id: UUID,
    themeData: Data,
  ) {
    self.id = id
    self.themeData = themeData
  }
}

@Table
public nonisolated struct BreakpointRuleRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var folderId: UUID?
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchModeRawValue: String
  public var interceptRequest: Bool
  public var interceptResponse: Bool
  public var sortOrder: Int
  public var limitsToDevices: Bool?

  public init(from rule: BreakpointRule, sortOrder: Int, spaceId: UUID = Space.defaultID) {
    id = rule.id
    self.spaceId = spaceId
    isEnabled = rule.isEnabled
    name = rule.name
    matchPattern = rule.matchPattern
    matchMethod = rule.matchMethod
    matchModeRawValue = rule.matchMode.rawValue
    interceptRequest = rule.interceptRequest
    interceptResponse = rule.interceptResponse
    self.sortOrder = sortOrder
  }

  public func toBreakpointRule() -> BreakpointRule {
    BreakpointRule(
      id: id,
      isEnabled: isEnabled,
      name: name,
      matchPattern: matchPattern,
      matchMethod: matchMethod,
      matchMode: MatchMode(rawValue: matchModeRawValue) ?? .glob,
      interceptRequest: interceptRequest,
      interceptResponse: interceptResponse,
    )
  }
}

@Table
public nonisolated struct RuleFolderRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var parentFolderId: UUID?
  public var name: String
  public var isEnabled: Bool
  public var sortOrder: Int
  public var isAgentFolder: Bool
  public var createdAtTimeInterval: Double
  public var limitsToDevices: Bool?

  public init(
    id: UUID,
    spaceId: UUID,
    parentFolderId: UUID? = nil,
    name: String,
    isEnabled: Bool,
    sortOrder: Int,
    isAgentFolder: Bool,
    createdAtTimeInterval: Double,
    limitsToDevices: Bool? = nil,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.parentFolderId = parentFolderId
    self.name = name
    self.isEnabled = isEnabled
    self.sortOrder = sortOrder
    self.isAgentFolder = isAgentFolder
    self.createdAtTimeInterval = createdAtTimeInterval
    self.limitsToDevices = limitsToDevices
  }
}

@Table
public nonisolated struct MapLocalRuleRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var folderId: UUID?
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchModeRawValue: String
  public var responseSourceRawValue: String
  public var responseBodyData: Data?
  public var responseContentType: String?
  public var statusCode: Int
  public var responseHeadersData: Data
  public var sortOrder: Int
  public var matchLimit: Int?
  public var limitsToDevices: Bool?

  public init(from rule: MapLocalRule, sortOrder: Int, spaceId: UUID = Space.defaultID) {
    id = rule.id
    self.spaceId = spaceId
    isEnabled = rule.isEnabled
    name = rule.name
    matchPattern = rule.matchPattern
    matchMethod = rule.matchMethod
    matchModeRawValue = rule.matchMode.rawValue
    responseSourceRawValue = rule.responseSource.rawValue
    responseBodyData = rule.responseBody.map { Data($0.utf8) }
    responseContentType = rule.responseContentType
    statusCode = rule.statusCode
    responseHeadersData = (try? JSONEncoder().encode(rule.responseHeaders.map { [$0.0, $0.1] })) ?? Data()
    self.sortOrder = sortOrder
    matchLimit = MapLocalRule.matchLimit(inRange: rule.matchLimit)
  }

  public func toMapLocalRule(localPath: String = "") -> MapLocalRule {
    let headers: [(String, String)] = {
      guard let decoded = try? JSONDecoder().decode([[String]].self, from: responseHeadersData) else {
        return []
      }
      return decoded.compactMap { pair in
        guard pair.count == 2 else { return nil }
        return (pair[0], pair[1])
      }
    }()

    return MapLocalRule(
      id: id,
      isEnabled: isEnabled,
      name: name,
      matchPattern: matchPattern,
      matchMethod: matchMethod,
      matchMode: MatchMode(rawValue: matchModeRawValue) ?? .glob,
      responseSource: ResponseSource(rawValue: responseSourceRawValue) ?? .localFile,
      localPath: localPath,
      responseBody: responseBodyData.flatMap { String(data: $0, encoding: .utf8) },
      responseContentType: responseContentType,
      statusCode: statusCode,
      responseHeaders: headers,
      matchLimit: MapLocalRule.matchLimit(inRange: matchLimit),
    )
  }
}

@Table
public nonisolated struct MapLocalFileBindingRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var localPath: String

  public init(
    id: UUID,
    localPath: String,
  ) {
    self.id = id
    self.localPath = localPath
  }
}

@Table
public nonisolated struct RuleDeviceRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var devicesData: Data

  public init(id: UUID, devicesData: Data) {
    self.id = id
    self.devicesData = devicesData
  }

  public init(id: UUID, devices: [RuleDevice]) throws {
    try self.init(id: id, devicesData: JSONEncoder().encode(devices))
  }

  public var devices: [RuleDevice] {
    (try? JSONDecoder().decode([RuleDevice].self, from: devicesData)) ?? []
  }
}

@Table
public nonisolated struct MapLocalRuleSchemaRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var schemaData: Data

  public init(id: UUID, schemaData: Data) {
    self.id = id
    self.schemaData = schemaData
  }
}

@Table
public nonisolated struct RewriteRuleRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var folderId: UUID?
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchModeRawValue: String
  public var actionsData: Data
  public var sortOrder: Int
  public var limitsToDevices: Bool?

  public init(from rule: RewriteRule, sortOrder: Int, spaceId: UUID = Space.defaultID) {
    id = rule.id
    self.spaceId = spaceId
    isEnabled = rule.isEnabled
    name = rule.name
    matchPattern = rule.matchPattern
    matchMethod = rule.matchMethod
    matchModeRawValue = rule.matchMode.rawValue
    actionsData = (try? JSONEncoder().encode(rule.actions)) ?? Data()
    self.sortOrder = sortOrder
  }

  public func toRewriteRule() -> RewriteRule {
    RewriteRule(
      id: id,
      isEnabled: isEnabled,
      name: name,
      matchPattern: matchPattern,
      matchMethod: matchMethod,
      matchMode: MatchMode(rawValue: matchModeRawValue) ?? .glob,
      actions: (try? JSONDecoder().decode([RewriteAction].self, from: actionsData)) ?? [],
    )
  }
}

@Table("privateMutedHostRecords")
public nonisolated struct MutedHostRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var host: String

  public init(host: String, spaceId: UUID = Space.defaultID) {
    let normalizedHost = Self.normalizedHost(host)
    id = Self.stableID(spaceId: spaceId, host: normalizedHost)
    self.spaceId = spaceId
    self.host = normalizedHost
  }

  public static func normalizedHost(_ host: String) -> String {
    var normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    while normalized.hasSuffix(".") {
      normalized.removeLast()
    }
    return normalized
  }

  public static func stableID(spaceId: UUID, host: String) -> UUID {
    let input = "\(spaceId.uuidString.lowercased())\u{0}\(normalizedHost(host))"
    var bytes = Array(SHA256.hash(data: Data(input.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return UUID(uuid: (
      bytes[0],
      bytes[1],
      bytes[2],
      bytes[3],
      bytes[4],
      bytes[5],
      bytes[6],
      bytes[7],
      bytes[8],
      bytes[9],
      bytes[10],
      bytes[11],
      bytes[12],
      bytes[13],
      bytes[14],
      bytes[15],
    ))
  }
}

@Table("mutedHostRecords")
public nonisolated struct LegacyMutedHostRecord: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var host: String

  public init(
    id: UUID,
    spaceId: UUID,
    host: String,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.host = host
  }
}

@Table
public nonisolated struct SavedRequestCollection: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var parentCollectionId: UUID?
  public var name: String
  public var sortOrder: Int
  public var createdAtTimeInterval: Double

  public init(
    id: UUID,
    spaceId: UUID,
    parentCollectionId: UUID? = nil,
    name: String,
    sortOrder: Int,
    createdAtTimeInterval: Double,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.parentCollectionId = parentCollectionId
    self.name = name
    self.sortOrder = sortOrder
    self.createdAtTimeInterval = createdAtTimeInterval
  }
}

@Table
public nonisolated struct SavedRequest: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var collectionId: UUID
  public var name: String
  public var method: String
  public var urlString: String
  public var headersData: Data
  public var bodyData: Data?
  public var sortOrder: Int
  public var createdAtTimeInterval: Double

  public init(
    id: UUID,
    collectionId: UUID,
    name: String,
    method: String,
    urlString: String,
    headersData: Data,
    bodyData: Data? = nil,
    sortOrder: Int,
    createdAtTimeInterval: Double,
  ) {
    self.id = id
    self.collectionId = collectionId
    self.name = name
    self.method = method
    self.urlString = urlString
    self.headersData = headersData
    self.bodyData = bodyData
    self.sortOrder = sortOrder
    self.createdAtTimeInterval = createdAtTimeInterval
  }
}

@Table
public nonisolated struct SavedRequestCaptureRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var capturesData: Data

  public init(id: UUID, capturesData: Data) {
    self.id = id
    self.capturesData = capturesData
  }
}

@Table
public nonisolated struct SavedRequestCollectionHeaderRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var headersData: Data

  public init(id: UUID, headersData: Data) {
    self.id = id
    self.headersData = headersData
  }
}

@Table
public nonisolated struct SavedRequestCollectionRefreshRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var requestId: UUID
  public var loginRequestId: UUID?

  public init(id: UUID, requestId: UUID, loginRequestId: UUID? = nil) {
    self.id = id
    self.requestId = requestId
    self.loginRequestId = loginRequestId
  }
}

@Table
public nonisolated struct SavedRequestCollectionAuthRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var authData: Data

  public init(id: UUID, authData: Data) {
    self.id = id
    self.authData = authData
  }
}

@Table
public nonisolated struct SavedRequestAuthRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var authData: Data

  public init(id: UUID, authData: Data) {
    self.id = id
    self.authData = authData
  }
}

@Table
public nonisolated struct SavedRequestUncheckedRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var rowsData: Data

  public init(id: UUID, rowsData: Data) {
    self.id = id
    self.rowsData = rowsData
  }
}

@Table
public nonisolated struct RequestVariableRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var name: String
  public var value: String
  public var isSecret: Bool
  public var sourceRequestName: String?
  public var updatedAtTimeInterval: Double
  public var sourceHost: String?
  public var environmentId: UUID?

  public init(
    id: UUID,
    spaceId: UUID,
    name: String,
    value: String,
    isSecret: Bool,
    sourceRequestName: String? = nil,
    updatedAtTimeInterval: Double,
    sourceHost: String? = nil,
    environmentId: UUID? = nil,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.name = name
    self.value = value
    self.isSecret = isSecret
    self.sourceRequestName = sourceRequestName
    self.updatedAtTimeInterval = updatedAtTimeInterval
    self.sourceHost = sourceHost
    self.environmentId = environmentId
  }
}

@Table
public nonisolated struct RequestVariableSourceRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var name: String
  public var host: String
  public var path: String?
  public var kind: String
  public var expression: String
  public var scheme: String?
  public var environmentId: UUID?

  public init(
    id: UUID,
    spaceId: UUID,
    name: String,
    host: String,
    path: String? = nil,
    kind: String,
    expression: String,
    scheme: String? = nil,
    environmentId: UUID? = nil,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.name = name
    self.host = host
    self.path = path
    self.kind = kind
    self.expression = expression
    self.scheme = scheme
    self.environmentId = environmentId
  }
}

@Table
public nonisolated struct RequestVariableSourceStateRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var isOn: Bool

  public init(id: UUID, isOn: Bool) {
    self.id = id
    self.isOn = isOn
  }
}

@Table
public nonisolated struct RequestEnvironmentRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var name: String

  public init(id: UUID, spaceId: UUID, name: String) {
    self.id = id
    self.spaceId = spaceId
    self.name = name
  }
}

@Table
public nonisolated struct RequestEnvironmentSelectionRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var environmentId: UUID

  public init(id: UUID, environmentId: UUID) {
    self.id = id
    self.environmentId = environmentId
  }
}

@Table
public nonisolated struct RequestEnvironmentQuestionRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var asks: Bool

  public init(id: UUID, asks: Bool) {
    self.id = id
    self.asks = asks
  }
}

public nonisolated struct CapturedRuleSet: Codable, Equatable, Sendable {
  public var rewriteRules: [RewriteRule]
  public var mapLocalRules: [MapLocalRule]
  public var breakpointRules: [BreakpointRule]
  public var folderPaths: [UUID: String]

  public var isEmpty: Bool {
    rewriteRules.isEmpty && mapLocalRules.isEmpty && breakpointRules.isEmpty
  }

  public var count: Int {
    rewriteRules.count + mapLocalRules.count + breakpointRules.count
  }

  public init(
    rewriteRules: [RewriteRule] = [],
    mapLocalRules: [MapLocalRule] = [],
    breakpointRules: [BreakpointRule] = [],
    folderPaths: [UUID: String] = [:],
  ) {
    self.rewriteRules = rewriteRules
    self.mapLocalRules = mapLocalRules
    self.breakpointRules = breakpointRules
    self.folderPaths = folderPaths
  }

  private enum CodingKeys: String, CodingKey {
    case rewriteRules
    case mapLocalRules
    case breakpointRules
    case folderPaths
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    rewriteRules = try container.decode([RewriteRule].self, forKey: .rewriteRules)
    mapLocalRules = try container.decode([MapLocalRule].self, forKey: .mapLocalRules)
    breakpointRules = try container.decode([BreakpointRule].self, forKey: .breakpointRules)
    folderPaths = try container.decodeIfPresent([UUID: String].self, forKey: .folderPaths) ?? [:]
  }
}

@Table
public nonisolated struct CaptureRunRecord: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var name: String
  public var startedAtTimeInterval: Double
  public var completedAtTimeInterval: Double?
  public var isPinned: Bool
  public var transactionCount: Int
  public var webSocketMessageCount: Int
  public var storedPayloadByteCount: Int
  public var tagsData: Data?
  public var environment: String?
  public var deviceLabel: String?
  public var clientSummary: String?
  public var notes: String?
  public var sessionTypeRawValue: String
  public var archivedAtTimeInterval: Double?
  public var rulesSnapshotData: Data?
  public var ruleSnapshotCount: Int

  public init(
    id: UUID = UUID(),
    spaceId: UUID = Space.defaultID,
    name: String,
    startedAt: Date = Date(),
    completedAt: Date? = nil,
    isPinned: Bool = false,
    transactionCount: Int = 0,
    webSocketMessageCount: Int = 0,
    storedPayloadByteCount: Int = 0,
    tags: [String] = [],
    environment: String? = nil,
    deviceLabel: String? = nil,
    clientSummary: String? = nil,
    notes: String? = nil,
    sessionType: SessionType = .snapshot,
    archivedAt: Date? = nil,
    ruleSnapshot: CapturedRuleSet? = nil,
  ) {
    self.id = id
    self.spaceId = spaceId
    self.name = name
    startedAtTimeInterval = startedAt.timeIntervalSinceReferenceDate
    completedAtTimeInterval = completedAt?.timeIntervalSinceReferenceDate
    self.isPinned = isPinned
    self.transactionCount = transactionCount
    self.webSocketMessageCount = webSocketMessageCount
    self.storedPayloadByteCount = storedPayloadByteCount
    tagsData = Self.encodeTags(tags)
    self.environment = environment
    self.deviceLabel = deviceLabel
    self.clientSummary = clientSummary
    self.notes = notes
    sessionTypeRawValue = sessionType.rawValue
    archivedAtTimeInterval = archivedAt?.timeIntervalSinceReferenceDate
    rulesSnapshotData = Self.encodeRuleSnapshot(ruleSnapshot)
    ruleSnapshotCount = ruleSnapshot?.count ?? 0
  }

  public var startedAt: Date {
    Date(timeIntervalSinceReferenceDate: startedAtTimeInterval)
  }

  public var completedAt: Date? {
    completedAtTimeInterval.map(Date.init(timeIntervalSinceReferenceDate:))
  }

  public var tags: [String] {
    guard let tagsData else { return [] }
    return (try? JSONDecoder().decode([String].self, from: tagsData)) ?? []
  }

  public var sessionType: SessionType {
    SessionType(rawValue: sessionTypeRawValue) ?? .snapshot
  }

  public var archivedAt: Date? {
    archivedAtTimeInterval.map(Date.init(timeIntervalSinceReferenceDate:))
  }

  public static func encodeTags(_ tags: [String]) -> Data? {
    tags.isEmpty ? nil : (try? JSONEncoder().encode(tags))
  }

  public var ruleSnapshot: CapturedRuleSet? {
    guard let rulesSnapshotData else { return nil }
    return try? JSONDecoder().decode(CapturedRuleSet.self, from: rulesSnapshotData)
  }

  public static func encodeRuleSnapshot(_ snapshot: CapturedRuleSet?) -> Data? {
    guard let snapshot, !snapshot.isEmpty else { return nil }
    return try? JSONEncoder().encode(snapshot)
  }
}

public nonisolated enum SessionType: String, Sendable {
  case recorded
  case snapshot
}

@Table
public nonisolated struct HttpTransactionRecord: Identifiable, Equatable, Sendable, Codable {
  public let id: UUID
  public var captureRunId: UUID
  public var sequenceNumber: Int
  public var method: String
  public var urlString: String
  public var host: String
  public var requestHeadersData: Data
  public var responseHeadersData: Data?
  public var statusCode: Int?
  public var statusMessage: String?
  public var requestSize: Int
  public var responseSize: Int?
  public var contentTypeRawValue: String
  public var connectionStateRawValue: String
  public var isHTTPS: Bool
  public var clientAddress: String?
  public var isSentByLens = false
  public var duplicateOf: UUID?
  public var nPlusOneGroup: UUID?
  public var clientAppName: String?
  public var clientAppBundleId: String?
  public var clientAppPath: String?
  public var clientSimulatorData: Data?
  public var startTimeInterval: Double
  public var requestSentTimeInterval: Double?
  public var firstByteTimeInterval: Double?
  public var completionTimeInterval: Double?
  public var isWebSocket: Bool
  public var webSocketMessageCount: Int
  public var highlightColorRawValue: String?
  public var appliedRulesData: Data?
  public var modifiedStatusCode: Int?
  public var modifiedStatusMessage: String?
  public var modifiedResponseHeadersData: Data?

  public init(from transaction: HttpTransaction, captureRunId: UUID, id: UUID? = nil) {
    self.id = id ?? transaction.id
    self.captureRunId = captureRunId
    sequenceNumber = transaction.sequenceNumber
    method = transaction.method
    urlString = transaction.url.absoluteString
    host = transaction.host
    requestHeadersData = Self.encodeHeaders(transaction.requestHeaders)
    responseHeadersData = transaction.responseHeaders.map(Self.encodeHeaders)
    statusCode = transaction.statusCode
    statusMessage = transaction.statusMessage
    requestSize = transaction.requestSize
    responseSize = transaction.responseSize
    contentTypeRawValue = transaction.contentType.captureRawValue
    connectionStateRawValue = transaction.connectionState.rawValue
    isHTTPS = transaction.isHTTPS
    clientAddress = transaction.clientAddress
    isSentByLens = transaction.isSentByLens
    duplicateOf = transaction.duplicateOf
    nPlusOneGroup = transaction.nPlusOneGroup
    clientAppName = transaction.clientApp?.name
    clientAppBundleId = transaction.clientApp?.bundleIdentifier
    clientAppPath = transaction.clientApp?.path
    clientSimulatorData = transaction.clientApp?.simulator.flatMap { try? JSONEncoder().encode($0) }
    startTimeInterval = transaction.startTime.timeIntervalSinceReferenceDate
    requestSentTimeInterval = transaction.requestSentTime?.timeIntervalSinceReferenceDate
    firstByteTimeInterval = transaction.firstByteTime?.timeIntervalSinceReferenceDate
    completionTimeInterval = transaction.completionTime?.timeIntervalSinceReferenceDate
    isWebSocket = transaction.isWebSocket
    webSocketMessageCount = transaction.webSocketMessageCount
    highlightColorRawValue = transaction.highlightColor?.rawValue
    appliedRulesData = Self.encodeAppliedRules(transaction.appliedRules)
    modifiedStatusCode = transaction.modifiedResponse.map(\.statusCode)
    modifiedStatusMessage = transaction.modifiedResponse?.statusMessage
    modifiedResponseHeadersData = transaction.modifiedResponse.map { Self.encodeHeaders($0.headers) }
  }

  public static func encodeHeaders(_ headers: [(String, String)]) -> Data {
    (try? JSONEncoder().encode(headers.map { [$0.0, $0.1] })) ?? Data()
  }

  public static func encodeAppliedRules(_ rules: [AppliedRule]) -> Data? {
    rules.isEmpty ? nil : (try? JSONEncoder().encode(rules))
  }

  public var appliedRules: [AppliedRule] {
    guard let appliedRulesData else { return [] }
    return (try? JSONDecoder().decode([AppliedRule].self, from: appliedRulesData)) ?? []
  }

  public func decodedRequestHeaders() -> [(String, String)] {
    Self.decodeHeaders(requestHeadersData)
  }

  public func decodedResponseHeaders() -> [(String, String)]? {
    responseHeadersData.map(Self.decodeHeaders)
  }

  public func decodedModifiedResponseHeaders() -> [(String, String)]? {
    modifiedResponseHeadersData.map(Self.decodeHeaders)
  }

  static func decodeHeaders(_ data: Data) -> [(String, String)] {
    guard let decoded = try? JSONDecoder().decode([[String]].self, from: data) else {
      return []
    }
    return decoded.compactMap { pair in
      guard pair.count == 2 else { return nil }
      return (pair[0], pair[1])
    }
  }
}

@Table
public nonisolated struct HttpBodyRecord: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var captureRunId: UUID
  public var transactionId: UUID
  public var phaseRawValue: String
  public var originalByteCount: Int
  public var storedByteCount: Int
  public var isTruncated: Bool
  public var compressionRawValue: String?
  public var sha256Hex: String?
  public var payloadData: Data

  public init(
    id: UUID,
    captureRunId: UUID,
    transactionId: UUID,
    phaseRawValue: String,
    originalByteCount: Int,
    storedByteCount: Int,
    isTruncated: Bool,
    compressionRawValue: String? = nil,
    sha256Hex: String? = nil,
    payloadData: Data,
  ) {
    self.id = id
    self.captureRunId = captureRunId
    self.transactionId = transactionId
    self.phaseRawValue = phaseRawValue
    self.originalByteCount = originalByteCount
    self.storedByteCount = storedByteCount
    self.isTruncated = isTruncated
    self.compressionRawValue = compressionRawValue
    self.sha256Hex = sha256Hex
    self.payloadData = payloadData
  }
}

@Table
public nonisolated struct WebSocketMessageRecord: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var captureRunId: UUID
  public var transactionId: UUID
  public var sortOrder: Int
  public var timestampTimeInterval: Double
  public var directionRawValue: String
  public var opcodeRawValue: String
  public var originalByteCount: Int
  public var storedByteCount: Int
  public var isTruncated: Bool

  public init(
    id: UUID = UUID(),
    captureRunId: UUID,
    transactionId: UUID,
    sortOrder: Int,
    timestamp: Date = Date(),
    directionRawValue: String,
    opcodeRawValue: String,
    originalByteCount: Int,
    storedByteCount: Int,
    isTruncated: Bool,
  ) {
    self.id = id
    self.captureRunId = captureRunId
    self.transactionId = transactionId
    self.sortOrder = sortOrder
    timestampTimeInterval = timestamp.timeIntervalSinceReferenceDate
    self.directionRawValue = directionRawValue
    self.opcodeRawValue = opcodeRawValue
    self.originalByteCount = originalByteCount
    self.storedByteCount = storedByteCount
    self.isTruncated = isTruncated
  }

  public var timestamp: Date {
    Date(timeIntervalSinceReferenceDate: timestampTimeInterval)
  }
}

@Table
public nonisolated struct WebSocketPayloadRecord: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var captureRunId: UUID
  public var messageId: UUID
  public var compressionRawValue: String?
  public var sha256Hex: String?
  public var payloadData: Data

  public init(
    id: UUID,
    captureRunId: UUID,
    messageId: UUID,
    compressionRawValue: String? = nil,
    sha256Hex: String? = nil,
    payloadData: Data,
  ) {
    self.id = id
    self.captureRunId = captureRunId
    self.messageId = messageId
    self.compressionRawValue = compressionRawValue
    self.sha256Hex = sha256Hex
    self.payloadData = payloadData
  }
}

public nonisolated enum HTTPBodyPhase: String, Sendable, Codable {
  case request
  case response
  case modifiedResponse
}

nonisolated extension ContentType {
  public var captureRawValue: String {
    switch self {
    case .json: "json"
    case .xml: "xml"
    case .html: "html"
    case let .image(subtype): "image/\(subtype)"
    case .formUrlEncoded: "formUrlEncoded"
    case .multipartFormData: "multipartFormData"
    case .plainText: "plainText"
    case .binary: "binary"
    case .unknown: "unknown"
    }
  }
}

public nonisolated enum LensDatabase {
  public static let cloudKitContainerIdentifier = "iCloud.com.whitehyun.Lens"

  public static func syncMetadataTableExists(in db: Database) throws -> Bool {
    let attachedDatabases = try #sql(
      "SELECT name FROM pragma_database_list",
      as: String.self,
    )
    .fetchAll(db)
    guard attachedDatabases.contains("sqlitedata_icloud") else { return false }

    return try #sql(
      """
      SELECT EXISTS (
        SELECT 1
        FROM sqlitedata_icloud.sqlite_master
        WHERE type = 'table'
          AND name = 'sqlitedata_icloud_metadata'
      )
      """,
      as: Bool.self,
    )
    .fetchOne(db) ?? false
  }

  public static func make(
    path: String? = nil,
    eraseDatabaseOnSchemaChange: Bool? = nil,
  ) throws -> any DatabaseWriter {
    var configuration = Configuration()
    // SQLite: GRDB fails a write at once while another process holds the lock.
    configuration.busyMode = .timeout(5)
    configuration.prepareDatabase { db in
      try db.attachMetadatabase(containerIdentifier: cloudKitContainerIdentifier)
    }
    let database = try SQLiteData.defaultDatabase(
      path: path ?? liveDatabasePath(),
      configuration: configuration,
    )
    let migrator = makeMigrator(eraseDatabaseOnSchemaChange: eraseDatabaseOnSchemaChange)
    try migrator.migrate(database)
    return database
  }

  public static func makeMigrator(eraseDatabaseOnSchemaChange: Bool? = nil) -> DatabaseMigrator {
    var migrator = DatabaseMigrator()
    #if DEBUG
    migrator.eraseDatabaseOnSchemaChange = eraseDatabaseOnSchemaChange ?? true
    #else
    migrator.eraseDatabaseOnSchemaChange = eraseDatabaseOnSchemaChange ?? false
    #endif
    migrator.registerMigration("Create SQLite persistence tables") { db in
      try #sql("""
        CREATE TABLE IF NOT EXISTS "configurationRecords" (
          "id" INTEGER PRIMARY KEY NOT NULL,
          "activeSpaceId" TEXT NOT NULL,
          "port" INTEGER NOT NULL,
          "bindAddress" TEXT NOT NULL,
          "mitmEnabled" INTEGER NOT NULL,
          "maxBodyCaptureSize" INTEGER NOT NULL,
          "excludedHostsData" BLOB NOT NULL,
          "maxPortRetries" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "spaceRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "name" TEXT NOT NULL,
          "colorHex" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "createdAtTimeInterval" REAL NOT NULL,
          "isShared" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "spaceThemeRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "themeData" BLOB NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "breakpointRuleRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "interceptRequest" INTEGER NOT NULL,
          "interceptResponse" INTEGER NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_breakpointRuleRecords_on_spaceId_sortOrder"
        ON "breakpointRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "mapLocalRuleRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "responseSourceRawValue" TEXT NOT NULL,
          "localPath" TEXT NOT NULL,
          "responseBody" TEXT,
          "responseContentType" TEXT,
          "statusCode" INTEGER NOT NULL,
          "responseHeadersData" BLOB NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_mapLocalRuleRecords_on_spaceId_sortOrder"
        ON "mapLocalRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "rewriteRuleRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "actionsData" BLOB NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_rewriteRuleRecords_on_spaceId_sortOrder"
        ON "rewriteRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "mutedHostRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "host" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_mutedHostRecords_on_spaceId"
        ON "mutedHostRecords"("spaceId")
        """)
      .execute(db)
    }

    migrator.registerMigration("Create capture persistence tables") { db in
      try #sql("""
        CREATE TABLE IF NOT EXISTS "captureRunRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "startedAtTimeInterval" REAL NOT NULL,
          "completedAtTimeInterval" REAL,
          "isPinned" INTEGER NOT NULL,
          "transactionCount" INTEGER NOT NULL,
          "webSocketMessageCount" INTEGER NOT NULL,
          "storedPayloadByteCount" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_captureRunRecords_on_spaceId_startedAtTimeInterval"
        ON "captureRunRecords"("spaceId", "startedAtTimeInterval")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "httpTransactionRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "captureRunId" TEXT NOT NULL REFERENCES "captureRunRecords"("id") ON DELETE CASCADE,
          "sequenceNumber" INTEGER NOT NULL,
          "method" TEXT NOT NULL,
          "urlString" TEXT NOT NULL,
          "host" TEXT NOT NULL,
          "requestHeadersData" BLOB NOT NULL,
          "responseHeadersData" BLOB,
          "statusCode" INTEGER,
          "statusMessage" TEXT,
          "requestSize" INTEGER NOT NULL,
          "responseSize" INTEGER,
          "contentTypeRawValue" TEXT NOT NULL,
          "connectionStateRawValue" TEXT NOT NULL,
          "isHTTPS" INTEGER NOT NULL,
          "clientAddress" TEXT,
          "startTimeInterval" REAL NOT NULL,
          "requestSentTimeInterval" REAL,
          "firstByteTimeInterval" REAL,
          "completionTimeInterval" REAL,
          "isWebSocket" INTEGER NOT NULL,
          "webSocketMessageCount" INTEGER NOT NULL,
          "highlightColorRawValue" TEXT
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_httpTransactionRecords_on_captureRunId_sequenceNumber"
        ON "httpTransactionRecords"("captureRunId", "sequenceNumber")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_httpTransactionRecords_on_captureRunId_host"
        ON "httpTransactionRecords"("captureRunId", "host")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_httpTransactionRecords_on_captureRunId_statusCode"
        ON "httpTransactionRecords"("captureRunId", "statusCode")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_httpTransactionRecords_on_captureRunId_startTimeInterval"
        ON "httpTransactionRecords"("captureRunId", "startTimeInterval")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "httpBodyRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "captureRunId" TEXT NOT NULL REFERENCES "captureRunRecords"("id") ON DELETE CASCADE,
          "transactionId" TEXT NOT NULL REFERENCES "httpTransactionRecords"("id") ON DELETE CASCADE,
          "phaseRawValue" TEXT NOT NULL,
          "originalByteCount" INTEGER NOT NULL,
          "storedByteCount" INTEGER NOT NULL,
          "isTruncated" INTEGER NOT NULL,
          "compressionRawValue" TEXT,
          "sha256Hex" TEXT,
          "payloadData" BLOB NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE UNIQUE INDEX IF NOT EXISTS "index_httpBodyRecords_on_transactionId_phaseRawValue"
        ON "httpBodyRecords"("transactionId", "phaseRawValue")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_httpBodyRecords_on_captureRunId"
        ON "httpBodyRecords"("captureRunId")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "webSocketMessageRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "captureRunId" TEXT NOT NULL REFERENCES "captureRunRecords"("id") ON DELETE CASCADE,
          "transactionId" TEXT NOT NULL REFERENCES "httpTransactionRecords"("id") ON DELETE CASCADE,
          "sortOrder" INTEGER NOT NULL,
          "timestampTimeInterval" REAL NOT NULL,
          "directionRawValue" TEXT NOT NULL,
          "opcodeRawValue" TEXT NOT NULL,
          "originalByteCount" INTEGER NOT NULL,
          "storedByteCount" INTEGER NOT NULL,
          "isTruncated" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_webSocketMessageRecords_on_transactionId_sortOrder"
        ON "webSocketMessageRecords"("transactionId", "sortOrder")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_webSocketMessageRecords_on_captureRunId_timestampTimeInterval"
        ON "webSocketMessageRecords"("captureRunId", "timestampTimeInterval")
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE IF NOT EXISTS "webSocketPayloadRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "captureRunId" TEXT NOT NULL REFERENCES "captureRunRecords"("id") ON DELETE CASCADE,
          "messageId" TEXT NOT NULL REFERENCES "webSocketMessageRecords"("id") ON DELETE CASCADE,
          "compressionRawValue" TEXT,
          "sha256Hex" TEXT,
          "payloadData" BLOB NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE UNIQUE INDEX IF NOT EXISTS "index_webSocketPayloadRecords_on_messageId"
        ON "webSocketPayloadRecords"("messageId")
        """)
      .execute(db)

      try #sql("""
        CREATE INDEX IF NOT EXISTS "index_webSocketPayloadRecords_on_captureRunId"
        ON "webSocketPayloadRecords"("captureRunId")
        """)
      .execute(db)
    }

    migrator.registerMigration("Add session metadata to captureRunRecords") { db in
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "tagsData" BLOB"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "environment" TEXT"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "deviceLabel" TEXT"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "clientSummary" TEXT"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "notes" TEXT"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "sessionTypeRawValue" TEXT NOT NULL DEFAULT 'snapshot'"#)
        .execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "archivedAtTimeInterval" REAL"#).execute(db)
    }

    migrator.registerMigration("Add rule snapshot columns for PS-118") { db in
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "rulesSnapshotData" BLOB"#).execute(db)
      try #sql(#"ALTER TABLE "captureRunRecords" ADD COLUMN "ruleSnapshotCount" INTEGER NOT NULL DEFAULT 0"#)
        .execute(db)
      try #sql(#"ALTER TABLE "httpTransactionRecords" ADD COLUMN "appliedRulesData" BLOB"#).execute(db)
    }
    migrator.registerMigration("Add modified response columns for PS-118") { db in
      try #sql(#"ALTER TABLE "httpTransactionRecords" ADD COLUMN "modifiedStatusCode" INTEGER"#).execute(db)
      try #sql(#"ALTER TABLE "httpTransactionRecords" ADD COLUMN "modifiedStatusMessage" TEXT"#).execute(db)
      try #sql(#"ALTER TABLE "httpTransactionRecords" ADD COLUMN "modifiedResponseHeadersData" BLOB"#)
        .execute(db)
    }

    migrator.registerMigration("Prepare workspace tables for CloudKit sync") { db in
      let defaultSpaceCreatedAt = Date().timeIntervalSinceReferenceDate
      try #sql("""
        INSERT OR IGNORE INTO "spaceRecords" (
          "id", "name", "colorHex", "sortOrder", "createdAtTimeInterval", "isShared"
        ) VALUES (
          \(bind: Space.defaultID), 'Default', \(bind: Space.defaultColorHex), 0,
          \(bind: defaultSpaceCreatedAt), 0
        )
        """)
      .execute(db)
      let mapLocalFileBindings = try #sql(
        #"SELECT "id", "localPath" FROM "mapLocalRuleRecords" WHERE "localPath" <> ''"#,
        as: (UUID, String).self,
      )
      .fetchAll(db)
      let mutedHosts = try #sql(
        #"SELECT "spaceId", "host" FROM "mutedHostRecords""#,
        as: (UUID, String).self,
      )
      .fetchAll(db)

      try #sql("""
        CREATE TABLE "spaceThemeRecords_cloudSync" (
          "id" TEXT PRIMARY KEY NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "themeData" BLOB NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        INSERT INTO "spaceThemeRecords_cloudSync" ("id", "themeData")
        SELECT "id", "themeData" FROM "spaceThemeRecords"
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "breakpointRuleRecords_cloudSync" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "interceptRequest" INTEGER NOT NULL,
          "interceptResponse" INTEGER NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        INSERT INTO "breakpointRuleRecords_cloudSync" (
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "interceptRequest", "interceptResponse", "sortOrder"
        )
        SELECT
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "interceptRequest", "interceptResponse", "sortOrder"
        FROM "breakpointRuleRecords"
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "mapLocalRuleRecords_cloudSync" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "responseSourceRawValue" TEXT NOT NULL,
          "responseBodyData" BLOB,
          "responseContentType" TEXT,
          "statusCode" INTEGER NOT NULL,
          "responseHeadersData" BLOB NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        INSERT INTO "mapLocalRuleRecords_cloudSync" (
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "responseSourceRawValue", "responseBodyData",
          "responseContentType", "statusCode", "responseHeadersData", "sortOrder"
        )
        SELECT
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "responseSourceRawValue", CAST("responseBody" AS BLOB),
          "responseContentType", "statusCode", "responseHeadersData", "sortOrder"
        FROM "mapLocalRuleRecords"
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "rewriteRuleRecords_cloudSync" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "isEnabled" INTEGER NOT NULL,
          "name" TEXT NOT NULL,
          "matchPattern" TEXT,
          "matchMethod" TEXT,
          "matchModeRawValue" TEXT NOT NULL,
          "actionsData" BLOB NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        INSERT INTO "rewriteRuleRecords_cloudSync" (
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "actionsData", "sortOrder"
        )
        SELECT
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "actionsData", "sortOrder"
        FROM "rewriteRuleRecords"
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "mutedHostRecords_cloudSync" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "host" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)
      for (spaceId, host) in mutedHosts {
        let normalizedHost = MutedHostRecord.normalizedHost(host)
        guard !normalizedHost.isEmpty else { continue }
        let id = MutedHostRecord.stableID(spaceId: spaceId, host: normalizedHost)
        try #sql("""
          INSERT OR REPLACE INTO "mutedHostRecords_cloudSync" ("id", "spaceId", "host")
          VALUES (\(bind: id), \(bind: spaceId), \(bind: normalizedHost))
          """)
        .execute(db)
      }

      try #sql(#"DROP TABLE "spaceThemeRecords""#).execute(db)
      try #sql(#"DROP TABLE "breakpointRuleRecords""#).execute(db)
      try #sql(#"DROP TABLE "mapLocalRuleRecords""#).execute(db)
      try #sql(#"DROP TABLE "rewriteRuleRecords""#).execute(db)
      try #sql(#"DROP TABLE "mutedHostRecords""#).execute(db)

      try #sql(#"ALTER TABLE "spaceThemeRecords_cloudSync" RENAME TO "spaceThemeRecords""#).execute(db)
      try #sql(#"ALTER TABLE "breakpointRuleRecords_cloudSync" RENAME TO "breakpointRuleRecords""#).execute(db)
      try #sql(#"ALTER TABLE "mapLocalRuleRecords_cloudSync" RENAME TO "mapLocalRuleRecords""#).execute(db)
      try #sql(#"ALTER TABLE "rewriteRuleRecords_cloudSync" RENAME TO "rewriteRuleRecords""#).execute(db)
      try #sql(#"ALTER TABLE "mutedHostRecords_cloudSync" RENAME TO "mutedHostRecords""#).execute(db)

      try #sql("""
        CREATE INDEX "index_breakpointRuleRecords_on_spaceId_sortOrder"
        ON "breakpointRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_mapLocalRuleRecords_on_spaceId_sortOrder"
        ON "mapLocalRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_rewriteRuleRecords_on_spaceId_sortOrder"
        ON "rewriteRuleRecords"("spaceId", "sortOrder")
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_mutedHostRecords_on_spaceId"
        ON "mutedHostRecords"("spaceId")
        """)
      .execute(db)
      try #sql("""
        CREATE TABLE "mapLocalFileBindingRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "mapLocalRuleRecords"("id") ON DELETE CASCADE,
          "localPath" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)
      for (id, localPath) in mapLocalFileBindings {
        try #sql("""
          INSERT INTO "mapLocalFileBindingRecords" ("id", "localPath")
          VALUES (\(bind: id), \(bind: localPath))
          """)
        .execute(db)
      }

      try #sql("""
        CREATE TRIGGER "reassign_capture_runs_before_space_delete"
        BEFORE DELETE ON "spaceRecords"
        WHEN OLD."id" <> '00000000-0000-0000-0000-000000000000'
        BEGIN
          UPDATE "captureRunRecords"
          SET "spaceId" = '00000000-0000-0000-0000-000000000000'
          WHERE "spaceId" = OLD."id";
        END
        """)
      .execute(db)
      try #sql("""
        CREATE TRIGGER "preserve_default_space_before_delete"
        BEFORE DELETE ON "spaceRecords"
        WHEN OLD."id" = '00000000-0000-0000-0000-000000000000'
        BEGIN
          SELECT RAISE(IGNORE);
        END
        """)
      .execute(db)
    }
    migrator.registerMigration("Add durable personal sync reseed snapshot") { db in
      try #sql("""
        CREATE TABLE "personalSyncReseedSnapshotRecords" (
          "id" INTEGER PRIMARY KEY NOT NULL,
          "snapshotData" BLOB NOT NULL
        ) STRICT
        """)
      .execute(db)
    }
    migrator.registerMigration("Add Collections workspace tables") { db in
      try #sql("""
        CREATE TABLE "savedRequestCollections" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "createdAtTimeInterval" REAL NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_savedRequestCollections_on_spaceId_sortOrder"
        ON "savedRequestCollections"("spaceId", "sortOrder")
        """)
      .execute(db)
      try #sql("""
        CREATE TABLE "savedRequests" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "collectionId" TEXT NOT NULL
            REFERENCES "savedRequestCollections"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "method" TEXT NOT NULL,
          "urlString" TEXT NOT NULL,
          "headersData" BLOB NOT NULL,
          "bodyData" BLOB,
          "sortOrder" INTEGER NOT NULL,
          "createdAtTimeInterval" REAL NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_savedRequests_on_collectionId_sortOrder"
        ON "savedRequests"("collectionId", "sortOrder")
        """)
      .execute(db)
    }
    migrator.registerMigration("Add private Shared Space persistence") { db in
      try #sql("""
        CREATE TABLE "spacePreferenceRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_spacePreferenceRecords_on_sortOrder_id"
        ON "spacePreferenceRecords"("sortOrder", "id")
        """)
      .execute(db)

      try #sql("""
        INSERT INTO "spacePreferenceRecords" ("id", "spaceId", "sortOrder")
        SELECT "id", "id", "sortOrder" FROM "spaceRecords"
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "localSpaceProvenanceRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "spaceRecords"("id") ON DELETE CASCADE
        ) STRICT
        """)
      .execute(db)

      let hasSyncMetadata = try syncMetadataTableExists(in: db)
      let spaces = try SpaceRecord.fetchAll(db)
      for space in spaces where space.id != Space.defaultID {
        let isProvenLocal: Bool
        if hasSyncMetadata {
          let metadata = try SyncMetadata.find(space.syncMetadataID).fetchOne(db)
          isProvenLocal = metadata == nil
            || (metadata?._isDeleted == false && metadata?.ownerName == CKCurrentUserDefaultName)
        } else {
          isProvenLocal = true
        }
        guard isProvenLocal else { continue }
        try LocalSpaceProvenanceRecord.insert {
          LocalSpaceProvenanceRecord(id: space.id)
        }
        .execute(db)
      }

      try #sql("""
        CREATE TABLE "workspaceSharingMigrationRecords" (
          "id" INTEGER PRIMARY KEY NOT NULL,
          "version" INTEGER NOT NULL,
          "stateRawValue" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "privateMutedHostRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL,
          "host" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)
      try #sql("""
        CREATE INDEX "index_privateMutedHostRecords_on_spaceId"
        ON "privateMutedHostRecords"("spaceId")
        """)
      .execute(db)

      let localSpaceIDs = try Set(LocalSpaceProvenanceRecord.select(\.id).fetchAll(db))
        .union([Space.defaultID])
      for legacyRecord in try LegacyMutedHostRecord.fetchAll(db)
        where localSpaceIDs.contains(legacyRecord.spaceId) {
        let privateRecord = MutedHostRecord(
          host: legacyRecord.host,
          spaceId: legacyRecord.spaceId,
        )
        try MutedHostRecord.upsert { privateRecord }.execute(db)
      }
    }
    migrator.registerMigration("Track legacy Muted Host cleanup") { db in
      try #sql("""
        CREATE TABLE "legacyMutedHostCleanupRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "recordName" TEXT NOT NULL,
          "zoneName" TEXT NOT NULL,
          "ownerName" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)
    }
    migrator.registerMigration("Add Rule folders") { db in
      try addRuleFolders(db)
    }
    migrator.registerMigration("Add Collection folders") { db in
      try db.execute(sql: #"ALTER TABLE "savedRequestCollections" ADD COLUMN "parentCollectionId" TEXT"#)
    }
    migrator.registerMigration("Add Sent by Lens to saved transactions") { db in
      try db.execute(
        sql: #"ALTER TABLE "httpTransactionRecords" ADD COLUMN "isSentByLens" INTEGER NOT NULL DEFAULT 0"#
      )
    }
    migrator.registerMigration("Inspect only listed hosts") { db in
      try db.execute(
        sql: #"ALTER TABLE "configurationRecords" RENAME COLUMN "excludedHostsData" TO "inspectedHostsData""#
      )
      try db.execute(sql: #"UPDATE "configurationRecords" SET "inspectedHostsData" = X'5B5D'"#)
    }
    migrator.registerMigration("Add client app to saved transactions") { db in
      for column in ["clientAppName", "clientAppBundleId", "clientAppPath"] {
        try db.execute(sql: #"ALTER TABLE "httpTransactionRecords" ADD COLUMN "\#(column)" TEXT"#)
      }
    }
    migrator.registerMigration("Add duplicate calls to saved transactions") { db in
      try db.execute(sql: #"ALTER TABLE "httpTransactionRecords" ADD COLUMN "duplicateOf" TEXT"#)
    }
    migrator.registerMigration("Keep API spec schemas with Map Local rules") { db in
      try db.execute(sql: """
        CREATE TABLE "mapLocalRuleSchemaRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "mapLocalRuleRecords"("id") ON DELETE CASCADE,
          "schemaData" BLOB NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Add N+1 calls to saved transactions") { db in
      try db.execute(sql: #"ALTER TABLE "httpTransactionRecords" ADD COLUMN "nPlusOneGroup" TEXT"#)
    }
    migrator.registerMigration("Add request variables") { db in
      try db.execute(sql: """
        CREATE TABLE "savedRequestCaptureRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequests"("id") ON DELETE CASCADE,
          "capturesData" BLOB NOT NULL
        ) STRICT
        """)
      try db.execute(sql: """
        CREATE TABLE "requestVariableRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "value" TEXT NOT NULL,
          "isSecret" INTEGER NOT NULL,
          "sourceRequestName" TEXT,
          "updatedAtTimeInterval" REAL NOT NULL
        ) STRICT
        """)
      try db.execute(sql: """
        CREATE UNIQUE INDEX "index_requestVariableRecords_on_spaceId_name"
        ON "requestVariableRecords"("spaceId", "name")
        """)
    }
    migrator.registerMigration("Add match limit to Map Local rules") { db in
      try db.execute(sql: #"ALTER TABLE "mapLocalRuleRecords" ADD COLUMN "matchLimit" INTEGER"#)
    }
    migrator.registerMigration("Add shared headers to collections") { db in
      try db.execute(sql: """
        CREATE TABLE "savedRequestCollectionHeaderRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequestCollections"("id") ON DELETE CASCADE,
          "headersData" BLOB NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Add traffic sources to variables") { db in
      try db.execute(sql: """
        CREATE TABLE "requestVariableSourceRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "host" TEXT NOT NULL,
          "path" TEXT,
          "kind" TEXT NOT NULL,
          "expression" TEXT NOT NULL,
          "scheme" TEXT
        ) STRICT
        """)
      try db.execute(sql: """
        CREATE INDEX "index_requestVariableSourceRecords_on_spaceId"
        ON "requestVariableSourceRecords"("spaceId")
        """)
      try db.execute(sql: """
        CREATE TABLE "requestVariableSourceStateRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "requestVariableSourceRecords"("id") ON DELETE CASCADE,
          "isOn" INTEGER NOT NULL
        ) STRICT
        """)
      try db.execute(sql: #"ALTER TABLE "requestVariableRecords" ADD COLUMN "sourceHost" TEXT"#)
    }
    migrator.registerMigration("Add refresh requests to collections") { db in
      try db.execute(sql: """
        CREATE TABLE "savedRequestCollectionRefreshRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequestCollections"("id") ON DELETE CASCADE,
          "requestId" TEXT NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Add environments to variables") { db in
      try db.execute(sql: """
        CREATE TABLE "requestEnvironmentRecords" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL
        ) STRICT
        """)
      try db.execute(sql: """
        CREATE INDEX "index_requestEnvironmentRecords_on_spaceId"
        ON "requestEnvironmentRecords"("spaceId")
        """)
      try db.execute(sql: """
        CREATE TABLE "requestEnvironmentSelectionRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
          "environmentId" TEXT NOT NULL
            REFERENCES "requestEnvironmentRecords"("id") ON DELETE CASCADE
        ) STRICT
        """)
      try db.execute(sql: """
        ALTER TABLE "requestVariableRecords" ADD COLUMN "environmentId" TEXT
          REFERENCES "requestEnvironmentRecords"("id") ON DELETE CASCADE
        """)
      try db.execute(sql: #"DROP INDEX "index_requestVariableRecords_on_spaceId_name""#)
      try db.execute(sql: """
        CREATE UNIQUE INDEX "index_requestVariableRecords_on_spaceId_environmentId_name"
        ON "requestVariableRecords"("spaceId", COALESCE("environmentId", ''), "name")
        """)
      try db.execute(sql: #"ALTER TABLE "requestVariableSourceRecords" ADD COLUMN "environmentId" TEXT"#)
    }
    migrator.registerMigration("Add auth settings to collections and saved requests") { db in
      try db.execute(sql: """
        CREATE TABLE "savedRequestCollectionAuthRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequestCollections"("id") ON DELETE CASCADE,
          "authData" BLOB NOT NULL
        ) STRICT
        """)
      try db.execute(sql: """
        CREATE TABLE "savedRequestAuthRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequests"("id") ON DELETE CASCADE,
          "authData" BLOB NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Pin Team Space releases per account on this Mac") { db in
      try db.execute(sql: """
        CREATE TABLE teamPins (
          space TEXT NOT NULL REFERENCES spaceRecords(id) ON DELETE CASCADE,
          user TEXT NOT NULL,
          snapshot BLOB NOT NULL,
          PRIMARY KEY(space, user)
        ) STRICT
        """)
    }
    migrator.registerMigration("Ask before sending with an environment") { db in
      try db.execute(sql: """
        CREATE TABLE "requestEnvironmentQuestionRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "requestEnvironmentRecords"("id") ON DELETE CASCADE,
          "asks" INTEGER NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Add login requests to collection refreshes") { db in
      try db.execute(sql: #"ALTER TABLE "savedRequestCollectionRefreshRecords" ADD COLUMN "loginRequestId" TEXT"#)
    }
    migrator.registerMigration("Keep deleted sessions for Undo") { db in
      let tables = [
        "captureRunRecords",
        "httpTransactionRecords",
        "httpBodyRecords",
        "webSocketMessageRecords",
        "webSocketPayloadRecords",
      ]
      for table in tables {
        try db.execute(sql: #"CREATE TABLE "deleted_\#(table)" AS SELECT * FROM "\#(table)" WHERE 0"#)
      }
    }
    migrator.registerMigration("Keep unchecked rows with saved requests") { db in
      try db.execute(sql: """
        CREATE TABLE "savedRequestUncheckedRecords" (
          "id" TEXT PRIMARY KEY NOT NULL
            REFERENCES "savedRequests"("id") ON DELETE CASCADE,
          "rowsData" BLOB NOT NULL
        ) STRICT
        """)
    }
    migrator.registerMigration("Add simulators to saved transactions") { db in
      for table in ["httpTransactionRecords", "deleted_httpTransactionRecords"] {
        try db.execute(sql: #"ALTER TABLE "\#(table)" ADD COLUMN "clientSimulatorData" BLOB"#)
      }
    }
    migrator.registerMigration("Let rules and folders apply to some devices") { db in
      try addRuleDevices(db)
    }
    return migrator
  }

  private static func addRuleDevices(_ db: Database) throws {
    try db.execute(sql: """
      CREATE TABLE "ruleDeviceRecords" (
        "id" TEXT PRIMARY KEY NOT NULL,
        "devicesData" BLOB NOT NULL
      ) STRICT
      """)
    for table in ["mapLocalRuleRecords", "rewriteRuleRecords", "breakpointRuleRecords", "ruleFolderRecords"] {
      try db.execute(sql: #"ALTER TABLE "\#(table)" ADD COLUMN "limitsToDevices" INTEGER"#)
      try db.execute(sql: """
        CREATE TRIGGER "forget_devices_after_delete_on_\(table)"
        AFTER DELETE ON "\(table)"
        BEGIN
          DELETE FROM "ruleDeviceRecords" WHERE "id" = OLD."id";
        END
        """)
    }
  }

  private static func addRuleFolders(_ db: Database) throws {
    try #sql("""
      CREATE TABLE "ruleFolderRecords" (
        "id" TEXT PRIMARY KEY NOT NULL,
        "spaceId" TEXT NOT NULL REFERENCES "spaceRecords"("id") ON DELETE CASCADE,
        "parentFolderId" TEXT,
        "name" TEXT NOT NULL,
        "isEnabled" INTEGER NOT NULL,
        "sortOrder" INTEGER NOT NULL,
        "isAgentFolder" INTEGER NOT NULL DEFAULT 0,
        "createdAtTimeInterval" REAL NOT NULL
      ) STRICT
      """)
    .execute(db)
    try #sql("""
      CREATE INDEX "index_ruleFolderRecords_on_spaceId_sortOrder"
      ON "ruleFolderRecords"("spaceId", "sortOrder")
      """)
    .execute(db)

    let tables = ["mapLocalRuleRecords", "rewriteRuleRecords", "breakpointRuleRecords"]
    for table in tables {
      try db.execute(sql: #"ALTER TABLE "\#(table)" ADD COLUMN "folderId" TEXT"#)
    }
  }

  public static var cloudKitEnvironment: String? {
    guard let task = SecTaskCreateFromSelf(nil) else { return nil }
    return SecTaskCopyValueForEntitlement(
      task,
      "com.apple.developer.icloud-container-environment" as CFString,
      nil,
    ) as? String
  }

  public static let appDataFolder: String =
    Bundle.main.object(forInfoDictionaryKey: "LensDataFolder") as? String ?? "Lens"

  public static func dataDirectoryName(
    cloudKitEnvironment: String?,
    appDataFolder: String = LensDatabase.appDataFolder,
  ) -> String {
    if cloudKitEnvironment == "Development" {
      return "Lens Development"
    }
    return appDataFolder.isEmpty ? "Lens" : appDataFolder
  }

  public static func liveDatabasePath(
    applicationSupportDirectory: URL? = nil,
    cloudKitEnvironment: String? = LensDatabase.cloudKitEnvironment,
    appDataFolder: String = LensDatabase.appDataFolder,
    fileManager: FileManager = .default,
  ) throws -> String {
    let supportDirectory = try applicationSupportDirectory ?? fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true,
    )
    let lensDirectory = supportDirectory.appendingPathComponent(
      dataDirectoryName(cloudKitEnvironment: cloudKitEnvironment, appDataFolder: appDataFolder),
      isDirectory: true,
    )
    try fileManager.createDirectory(at: lensDirectory, withIntermediateDirectories: true)
    return lensDirectory.appendingPathComponent("Lens.sqlite").path
  }

  public static func makeTemporary() throws -> any DatabaseWriter {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lens-\(UUID().uuidString).sqlite")
    return try make(path: url.path)
  }
}

extension DependencyValues {
  public mutating func bootstrapDatabase() throws {
    defaultDatabase = try LensDatabase.make()
  }
}

extension HttpTransactionRecord {
  public nonisolated var clientApp: TrafficClientApp? {
    guard let clientAppName, let clientAppPath else { return nil }
    return TrafficClientApp(
      name: clientAppName,
      bundleIdentifier: clientAppBundleId,
      path: clientAppPath,
      simulator: clientSimulatorData.flatMap { try? JSONDecoder().decode(TrafficSimulator.self, from: $0) },
    )
  }
}
