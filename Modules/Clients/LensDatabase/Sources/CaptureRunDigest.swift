import Foundation
import ProxyEngine
import SQLiteData

public struct CaptureRunDigest: Equatable, Sendable {
  public enum Sender: Equatable, Sendable {
    case app(TrafficClientApp)
    case client(TrafficClient)
  }

  public var hosts: [String]
  public var requestCount: Int
  public var connectionCount: Int
  public var failedCount: Int
  public var sender: Sender?

  public init(
    hosts: [String] = [],
    requestCount: Int = 0,
    connectionCount: Int = 0,
    failedCount: Int = 0,
    sender: Sender? = nil,
  ) {
    self.hosts = hosts
    self.requestCount = requestCount
    self.connectionCount = connectionCount
    self.failedCount = failedCount
    self.sender = sender
  }
}

extension CaptureRunDigest {
  private static let platformSampleSize = 50

  public init(runID: UUID, db: Database) throws {
    let groups = try HttpTransactionRecord
      .where { $0.captureRunId.eq(runID) }
      .group {
        (
          $0.method.eq("CONNECT"),
          $0.host,
          $0.isSentByLens,
          $0.clientAddress,
          $0.clientAppName,
          $0.clientAppBundleId,
          $0.clientAppPath,
        )
      }
      .select {
        RequestGroup.Columns(
          isConnection: $0.method.eq("CONNECT"),
          host: $0.host,
          isSentByLens: $0.isSentByLens,
          clientAddress: $0.clientAddress,
          appName: $0.clientAppName,
          appBundleIdentifier: $0.clientAppBundleId,
          appPath: $0.clientAppPath,
          count: $0.id.count(),
          failedCount: $0.id.count(
            filter: $0.connectionStateRawValue.eq(ConnectionState.failed.rawValue).or(($0.statusCode ?? 0).gte(400))
          ),
        )
      }
      .fetchAll(db)

    let requests = groups.filter { !$0.isConnection }
    let connections = groups.filter(\.isConnection)
    let told = requests.isEmpty ? connections : requests
    self.init(
      hosts: Self.busiestFirst(told, by: \.host),
      requestCount: requests.reduce(0) { $0 + $1.count },
      connectionCount: connections.reduce(0) { $0 + $1.count },
      failedCount: requests.reduce(0) { $0 + $1.failedCount },
    )
    sender = try Self.sender(of: told, runID: runID, db: db)
  }

  private static func busiestFirst(_ groups: [RequestGroup], by key: (RequestGroup) -> String) -> [String] {
    groups
      .reduce(into: [String: Int]()) { $0[key($1), default: 0] += $1.count }
      .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
      .map(\.key)
  }

  private static func sender(of groups: [RequestGroup], runID: UUID, db: Database) throws -> Sender? {
    guard let busiest = busiestFirst(groups, by: \.senderKey).first else { return nil }
    let own = groups.filter { $0.senderKey == busiest }
    if let app = own.lazy.compactMap(\.app).first {
      return .app(app)
    }
    guard let id = own.first?.clientID else { return nil }
    let count = own.reduce(0) { $0 + $1.count }
    let isConnections = own.allSatisfy(\.isConnection)
    if id == .unknown, isConnections {
      return nil
    }
    guard id.address != nil else { return .client(TrafficClient(id: id, requestCount: count)) }
    let platform = try platform(ofAddresses: own.map(\.clientAddress), isConnections: isConnections, runID: runID, db: db)
    return .client(TrafficClient(id: id, platform: platform, requestCount: count))
  }

  private static func platform(
    ofAddresses addresses: [String?],
    isConnections: Bool,
    runID: UUID,
    db: Database,
  ) throws -> ClientPlatform? {
    let headers = try HttpTransactionRecord
      .where { $0.captureRunId.eq(runID) && $0.clientAddress.in(addresses) && !$0.isSentByLens }
      .where { $0.method.eq("CONNECT").eq(isConnections) }
      .order(by: \.sequenceNumber)
      .limit(platformSampleSize)
      .select(\.requestHeadersData)
      .fetchAll(db)
    let votes = headers.reduce(into: [ClientPlatform: Int]()) { votes, data in
      if let platform = ClientPlatform.detect(headers: HttpTransactionRecord.decodeHeaders(data)) {
        votes[platform, default: 0] += 1
      }
    }
    return ClientPlatform.leading(in: votes)
  }
}

@Selection
private struct RequestGroup {
  let isConnection: Bool
  let host: String
  let isSentByLens: Bool
  let clientAddress: String?
  let appName: String?
  let appBundleIdentifier: String?
  let appPath: String?
  let count: Int
  let failedCount: Int

  var clientID: TrafficClientID {
    TrafficClientID(clientAddress: clientAddress, isSentByLens: isSentByLens)
  }

  var app: TrafficClientApp? {
    guard let appName, let appPath else { return nil }
    return TrafficClientApp(name: appName, bundleIdentifier: appBundleIdentifier, path: appPath)
  }

  var senderKey: String {
    app.map { "app:\($0.id)" } ?? "client:\(clientID.rawValue)"
  }
}
