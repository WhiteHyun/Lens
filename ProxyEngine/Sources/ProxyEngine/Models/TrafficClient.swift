import Foundation

public enum TrafficClientID: Hashable, Sendable {
  case lens
  case thisMac
  case simulator(TrafficSimulator.ID)
  case device(String)
  case unknown

  public init(clientAddress: String?, isSentByLens: Bool = false, simulator: TrafficSimulator.ID? = nil) {
    if isSentByLens {
      self = .lens
    } else if let simulator {
      self = .simulator(simulator)
    } else if let address = clientAddress.map(Self.normalized), !address.isEmpty {
      self = Self.isLoopback(address) ? .thisMac : .device(address)
    } else {
      self = .unknown
    }
  }

  public var isSimulator: Bool {
    if case .simulator = self {
      return true
    }
    return false
  }

  public func includes(_ other: TrafficClientID) -> Bool {
    self == other || (self == .thisMac && other.isSimulator)
  }

  public var address: String? {
    if case let .device(address) = self {
      return address
    }
    return nil
  }

  public var rawValue: String {
    switch self {
    case .lens: "lens"
    case .thisMac: "this-mac"
    case let .simulator(udid): "simulator:\(udid)"
    case let .device(address): address
    case .unknown: "unknown"
    }
  }

  static func normalized(_ address: String) -> String {
    let lower = address.lowercased()
    return lower.hasPrefix("::ffff:") && lower.contains(".") ? String(lower.dropFirst(7)) : lower
  }

  public static func isLoopback(_ address: String?) -> Bool {
    guard let address = address.map(normalized) else { return false }
    return address == "::1" || address == "0:0:0:0:0:0:0:1" || address.hasPrefix("127.")
  }

  static func isLinkLocal(_ address: String) -> Bool {
    address.lowercased().hasPrefix("fe80:")
  }

  public static func isOnThisMac(client: String?, proxy: String?) -> Bool {
    guard let client = client.map(normalized), !client.isEmpty else { return false }
    return isLoopback(client) || client == proxy.map(normalized)
  }

  public static func recordedAddress(client: String?, proxy: String?) -> String? {
    guard let client, !isLoopback(client), isOnThisMac(client: client, proxy: proxy) else { return client }
    return "127.0.0.1"
  }
}

extension HttpTransaction {
  public var clientID: TrafficClientID {
    TrafficClientID(
      clientAddress: clientAddress,
      isSentByLens: isSentByLens,
      simulator: clientApp?.simulator?.udid,
    )
  }

  public func isSent(by device: TrafficClientID?, app: TrafficClientApp.ID? = nil) -> Bool {
    guard let app else { return device?.includes(clientID) ?? true }
    return clientApp?.id == app && (device == nil || device == clientID)
  }
}

public enum ClientPlatform: String, Codable, Sendable, CaseIterable {
  case iPhone
  case iPad
  case android
  case mac
  case windows
  case linux
  case apple

  public var name: String {
    switch self {
    case .iPhone: "iPhone"
    case .iPad: "iPad"
    case .android: "Android"
    case .mac: "Mac"
    case .windows: "Windows PC"
    case .linux: "Linux"
    case .apple: "Apple Device"
    }
  }

  public static let hintHeaderNames: Set<String> = [
    "x-platform",
    "x-os",
    "x-client-platform",
    "x-device-platform",
    "x-client-os",
    "x-device-os",
    "x-app-platform",
    "sec-ch-ua-platform",
  ]

  public static func detect(headers: [(String, String)]) -> ClientPlatform? {
    if let hinted = hinted(headers: headers) {
      return hinted
    }
    let userAgent = headers.first { $0.0.caseInsensitiveCompare("user-agent") == .orderedSame }?.1
    return userAgent.flatMap { detect(userAgent: $0.lowercased()) }
  }

  public static func leading(in votes: [ClientPlatform: Int]) -> ClientPlatform? {
    let specific = votes.filter { $0.key != .apple }
    let order = ClientPlatform.allCases
    let leader = specific.max { lhs, rhs in
      lhs.value != rhs.value
        ? lhs.value < rhs.value
        : (order.firstIndex(of: lhs.key) ?? 0) > (order.firstIndex(of: rhs.key) ?? 0)
    }
    return leader?.key ?? votes.first?.key
  }

  public static func hinted(headers: [(String, String)]) -> ClientPlatform? {
    guard let value = headers.first(where: { hintHeaderNames.contains($0.0.lowercased()) })?.1 else { return nil }
    let tokens = Set(value.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    if !tokens.isDisjoint(with: ["ipad", "ipados"]) {
      return .iPad
    }
    if !tokens.isDisjoint(with: ["ios", "iphone"]) {
      return .iPhone
    }
    if tokens.contains("android") {
      return .android
    }
    if !tokens.isDisjoint(with: ["mac", "macos", "osx", "macosx"]) {
      return .mac
    }
    if tokens.contains("windows") {
      return .windows
    }
    if tokens.contains("linux") {
      return .linux
    }
    return nil
  }

  public static func detect(userAgent: String) -> ClientPlatform? {
    if userAgent.contains("ipad") || userAgent.contains("cpu os ") {
      return .iPad
    }
    if userAgent.contains("iphone") || userAgent.contains("ipod") || hasWord("ios", in: userAgent) {
      return .iPhone
    }
    if userAgent.contains("android") || userAgent.contains("dalvik/") || userAgent.hasPrefix("okhttp/") {
      return .android
    }
    if userAgent.contains("macintosh") || userAgent.contains("mac os x") || userAgent.contains("macos") {
      return .mac
    }
    if userAgent.contains("windows nt") {
      return .windows
    }
    if userAgent.contains("linux") || userAgent.contains("x11;") {
      return .linux
    }
    if userAgent.contains("cfnetwork") || userAgent.contains("darwin/") {
      return .apple
    }
    return nil
  }
}

extension ClientPlatform {
  private static func hasWord(_ word: String, in text: String) -> Bool {
    var searchRange = text.startIndex ..< text.endIndex
    while let found = text.range(of: word, range: searchRange) {
      let startsWord = found.lowerBound == text.startIndex || !isWordCharacter(text[text.index(before: found.lowerBound)])
      let endsWord = found.upperBound == text.endIndex || !isWordCharacter(text[found.upperBound])
      if startsWord, endsWord {
        return true
      }
      searchRange = found.upperBound ..< text.endIndex
    }
    return false
  }

  private static func isWordCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber
  }
}

public struct TrafficClient: Identifiable, Equatable, Sendable {
  public let id: TrafficClientID
  public let platform: ClientPlatform?
  public let simulator: TrafficSimulator?
  public let requestCount: Int

  public init(
    id: TrafficClientID,
    platform: ClientPlatform? = nil,
    simulator: TrafficSimulator? = nil,
    requestCount: Int = 0,
  ) {
    self.id = id
    self.platform = platform
    self.simulator = simulator
    self.requestCount = requestCount
  }

  public var name: String {
    switch id {
    case .lens: "Lens"
    case .thisMac: "This Mac"
    case .simulator: simulator?.name ?? "Simulator"
    case .device: platform?.name ?? "Device"
    case .unknown: "Unknown"
    }
  }
}

public struct TrafficClientRoster: Equatable, Sendable {
  private struct Tally: Equatable, Sendable {
    var requestCount = 0
    var hostCounts: [String: Int] = [:]
    var apps: [String: AppTally] = [:]
    var simulator: TrafficSimulator?
    private var votes: [ClientPlatform: Int] = [:]
    private(set) var platform: ClientPlatform?

    mutating func vote(_ voted: ClientPlatform) {
      votes[voted, default: 0] += 1
      platform = ClientPlatform.leading(in: votes)
    }

    func requests(to host: String?) -> Int {
      host.map { hostCounts[$0] ?? 0 } ?? requestCount
    }
  }

  private struct AppTally: Equatable, Sendable {
    var app: TrafficClientApp
    var requestCount = 0
    var hostCounts: [String: Int] = [:]

    func requests(to host: String?) -> Int {
      host.map { hostCounts[$0] ?? 0 } ?? requestCount
    }
  }

  private var tallies: [TrafficClientID: Tally] = [:]

  public init() {
  }

  public init(_ transactions: some Sequence<HttpTransaction>) {
    for transaction in transactions {
      add(transaction)
    }
  }

  public var isEmpty: Bool {
    tallies.isEmpty
  }

  public var hasOtherDevices: Bool {
    tallies.keys.contains { $0.address != nil }
  }

  public var hasSeveralDevices: Bool {
    tallies.keys.count { $0 != .lens && !$0.isSimulator } > 1
  }

  public var hasApps: Bool {
    tallies[.thisMac]?.apps.isEmpty == false || tallies.keys.contains(where: \.isSimulator)
  }

  public var hasSeveralSenders: Bool {
    hasSeveralDevices || hasSeveralSenders(of: .thisMac)
  }

  public func hasSeveralSenders(of id: TrafficClientID, host: String? = nil) -> Bool {
    senderCount(of: id, host: host) > 1
  }

  private func senderCount(of id: TrafficClientID, host: String?) -> Int {
    guard let tally = tallies[id] else { return 0 }
    var senders = 0
    var namedRequests = 0
    for app in tally.apps.values {
      let requests = app.requests(to: host)
      senders += requests > 0 ? 1 : 0
      namedRequests += requests
    }
    if id == .thisMac {
      for (simulator, tally) in tallies where simulator.isSimulator {
        senders += senderCount(of: simulator, host: host)
        namedRequests += tally.requests(to: host)
      }
    }
    return senders + (namedRequests < tally.requests(to: host) ? 1 : 0)
  }

  public mutating func add(_ transaction: HttpTransaction) {
    add(
      transaction.clientID,
      host: transaction.host,
      headers: transaction.requestHeaders,
      app: transaction.clientApp,
    )
  }

  public mutating func add(
    _ id: TrafficClientID,
    host: String,
    headers: [(String, String)],
    app: TrafficClientApp? = nil,
  ) {
    var tally = tallies[id] ?? Tally()
    tally.requestCount += 1
    tally.hostCounts[host, default: 0] += 1
    if id == .thisMac || id.isSimulator, let app {
      var appTally = tally.apps[app.id] ?? AppTally(app: app)
      appTally.requestCount += 1
      appTally.hostCounts[host, default: 0] += 1
      tally.apps[app.id] = appTally
      tally.simulator = app.simulator
    }
    if case .device = id, let platform = ClientPlatform.detect(headers: headers) {
      tally.vote(platform)
    }
    tallies[id] = tally
    if id.isSimulator {
      tallies[.thisMac, default: Tally()].requestCount += 1
      tallies[.thisMac, default: Tally()].hostCounts[host, default: 0] += 1
    }
  }

  public mutating func removeAll() {
    tallies.removeAll(keepingCapacity: true)
  }

  public func client(_ id: TrafficClientID) -> TrafficClient? {
    tallies[id].map { client(id, $0) }
  }

  public func label(for id: TrafficClientID) -> TrafficClient {
    client(id) ?? TrafficClient(id: id)
  }

  public func label(for transaction: HttpTransaction) -> TrafficClient {
    let id = transaction.clientID
    return client(id) ?? TrafficClient(id: id, simulator: transaction.clientApp?.simulator)
  }

  private func client(_ id: TrafficClientID, _ tally: Tally) -> TrafficClient {
    TrafficClient(id: id, platform: tally.platform, simulator: tally.simulator, requestCount: tally.requestCount)
  }

  public func requestCount(
    of id: TrafficClientID,
    app: TrafficClientApp.ID? = nil,
    host: String? = nil,
  ) -> Int {
    guard let tally = tallies[id] else { return 0 }
    return app.map { tally.apps[$0]?.requests(to: host) ?? 0 } ?? tally.requests(to: host)
  }

  public func hosts(of id: TrafficClientID, app: TrafficClientApp.ID? = nil) -> [(host: String, count: Int)] {
    let counts = app.map { tallies[id]?.apps[$0]?.hostCounts ?? [:] } ?? tallies[id]?.hostCounts ?? [:]
    return counts
      .map { (host: $0.key, count: $0.value) }
      .sorted { lhs, rhs in
        lhs.count != rhs.count ? lhs.count > rhs.count : lhs.host < rhs.host
      }
  }

  public func apps(of id: TrafficClientID) -> [(app: TrafficClientApp, count: Int)] {
    (tallies[id]?.apps.values.map { (app: $0.app, count: $0.requestCount) } ?? [])
      .sorted { lhs, rhs in
        if lhs.count != rhs.count {
          return lhs.count > rhs.count
        }
        let order = lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name)
        return order != .orderedSame ? order == .orderedAscending : lhs.app.id < rhs.app.id
      }
  }

  public func app(_ appID: TrafficClientApp.ID, of id: TrafficClientID) -> TrafficClientApp? {
    tallies[id]?.apps[appID]?.app
  }

  public func appName(_ appID: TrafficClientApp.ID, of id: TrafficClientID) -> String {
    app(appID, of: id)?.name ?? TrafficClientApp.name(readFromID: appID)
  }

  public var clients: [TrafficClient] {
    clients(where: { !$0.isSimulator })
  }

  public var simulators: [TrafficClient] {
    clients(where: \.isSimulator)
  }

  private func clients(where isListed: (TrafficClientID) -> Bool) -> [TrafficClient] {
    tallies
      .filter { isListed($0.key) }
      .map { client($0.key, $0.value) }
      .sorted { lhs, rhs in
        lhs.requestCount != rhs.requestCount
          ? lhs.requestCount > rhs.requestCount
          : lhs.id.rawValue < rhs.id.rawValue
      }
  }
}
