import Foundation
import LensFoundation
import ProxyEngine

public struct TrafficPage: Hashable, Sendable {
  public var host: String?
  public var device: TrafficClientID?
  public var app: TrafficClientApp.ID?

  public init(host: String? = nil, device: TrafficClientID? = nil, app: TrafficClientApp.ID? = nil) {
    self.host = host
    self.device = device
    self.app = app
  }

  public static let wholeCapture: TrafficPage = .init()

  public var isWholeCapture: Bool {
    self == .wholeCapture
  }

  @MainActor
  public func holds(_ transaction: HttpTransaction) -> Bool {
    if let host, transaction.host != host {
      return false
    }
    return transaction.isSent(by: device, app: app)
  }

  @MainActor
  func narrowed(toHostOf request: HttpTransaction) -> TrafficPage {
    TrafficPage(host: request.host, device: device, app: app)
  }

  @MainActor
  func narrowed(toSenderOf request: HttpTransaction) -> TrafficPage {
    let device = request.clientID
    let hasAppPages = TrafficClientID.thisMac.includes(device)
    return TrafficPage(host: host, device: device, app: hasAppPages ? request.clientApp?.id : nil)
  }

  @MainActor
  public func transactionIDs(in transactions: [HttpTransaction]) -> Set<UUID> {
    var ids = Set<UUID>()
    for transaction in transactions where holds(transaction) {
      ids.insert(transaction.id)
    }
    return ids
  }

  @MainActor
  public func transactionCount(in store: TrafficStore) -> Int {
    if let device {
      return store.clientRoster.requestCount(of: device, app: app, host: host)
    }
    if app != nil {
      return store.transactions.count(where: holds)
    }
    if let host {
      return store.transactionCount(forHost: host)
    }
    return store.transactions.count
  }

  public func title(devices: TrafficClientRoster = .init()) -> String {
    let client = device.map { devices.label(for: $0) }
    let appName = device.flatMap { device in
      app.map { TrafficClientApp.title($0, on: device, devices: devices) }
    }
    switch (host, client) {
    case let (host?, client?): return "\(host) · \(appName ?? client.localizedName())"
    case let (host?, nil): return host
    case let (nil, client?): return appName ?? client.localizedDescription()
    case (nil, nil): return String(localized: "Traffic")
    }
  }

  public func clearTitle(devices: TrafficClientRoster = .init()) -> String {
    isWholeCapture
      ? String(localized: "Clear All Traffic")
      : String(localized: "Clear Traffic for \(title(devices: devices))")
  }
}

extension TrafficClientApp {
  static func title(_ app: ID, on device: TrafficClientID, devices: TrafficClientRoster) -> String {
    let name = devices.appName(app, of: device)
    return device.isSimulator ? "\(name) · \(devices.label(for: device).localizedName())" : name
  }

  var titleWithSimulator: String {
    simulator.map { "\(name) · \($0.name)" } ?? name
  }
}
