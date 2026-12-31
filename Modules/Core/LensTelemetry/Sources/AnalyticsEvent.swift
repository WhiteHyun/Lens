import CryptoKit
import Foundation

public enum TelemetryNetwork {
  public static let directSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [
      kCFNetworkProxiesHTTPEnable: false,
      kCFNetworkProxiesHTTPSEnable: false,
      kCFNetworkProxiesProxyAutoConfigEnable: false,
      kCFNetworkProxiesProxyAutoDiscoveryEnable: false,
    ]
    configuration.timeoutIntervalForRequest = 30
    configuration.waitsForConnectivity = false
    return URLSession(configuration: configuration)
  }()
}

public enum AnalyticsValue: Codable, Equatable, Sendable {
  case string(String)
  case int(Int)
  case bool(Bool)

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Int.self) {
      self = .int(value)
    } else {
      self = try .string(container.decode(String.self))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case let .string(value): try container.encode(value)
    case let .int(value): try container.encode(value)
    case let .bool(value): try container.encode(value)
    }
  }
}

public struct AnalyticsEvent: Codable, Equatable, Sendable {
  public var name: String
  public var time: Date
  public var properties: [String: AnalyticsValue]
  // Amplitude: keeps one event per id, so a day's counts sent twice count once.
  public var insertID: String
  public let appVersion: String?

  public init(
    name: String,
    time: Date,
    properties: [String: AnalyticsValue] = [:],
    insertID: String? = nil,
    appVersion: String = AnalyticsContext.runningVersion,
  ) {
    self.appVersion = appVersion
    self.name = name
    self.time = time
    self.properties = properties
    self.insertID = insertID ?? UUID().uuidString
  }

  public static func appLaunched(at time: Date = .now) -> AnalyticsEvent {
    AnalyticsEvent(name: "app_launched", time: time)
  }

  public static func feedbackSent(kind: String, at time: Date = .now) -> AnalyticsEvent {
    AnalyticsEvent(name: "feedback_sent", time: time, properties: ["kind": .string(kind)])
  }

  static func insertID(_ parts: String..., version: String? = nil) -> String {
    let components = version.map { parts + [$0] } ?? parts
    let digest = SHA256.hash(data: Data(components.joined(separator: "|").utf8))
    return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

public struct AmplitudeBatch: Encodable, Sendable {
  public static let endpoint: URL = .init(string: "https://api2.amplitude.com/2/httpapi")!
  public static let maxEvents = 100

  struct Event: Encodable {
    var deviceID: String
    var eventType: String
    var time: Int64
    var insertID: String
    var eventProperties: [String: AnalyticsValue]
    var appVersion: String
    var osName: String
    var osVersion: String
    var platform: String

    enum CodingKeys: String, CodingKey {
      case deviceID = "device_id"
      case eventType = "event_type"
      case time
      case insertID = "insert_id"
      case eventProperties = "event_properties"
      case appVersion = "app_version"
      case osName = "os_name"
      case osVersion = "os_version"
      case platform
    }
  }

  struct Options: Encodable {
    var minIDLength: Int

    enum CodingKeys: String, CodingKey {
      case minIDLength = "min_id_length"
    }
  }

  var apiKey: String
  var events: [Event]
  var options: Options = .init(minIDLength: 1)

  enum CodingKeys: String, CodingKey {
    case apiKey = "api_key"
    case events
    case options
  }

  public init(apiKey: String, deviceID: String, context: AnalyticsContext, events: [AnalyticsEvent]) {
    self.apiKey = apiKey
    self.events = events.map { event in
      Event(
        deviceID: deviceID,
        eventType: event.name,
        time: Int64((event.time.timeIntervalSince1970 * 1000).rounded()),
        insertID: event.insertID,
        eventProperties: event.properties.merging([
          "arch": .string(context.architecture),
          "event_app_version": .string(event.appVersion ?? "unknown"),
        ]) { _, authoritative in authoritative },
        appVersion: event.appVersion ?? "unknown",
        osName: "macOS",
        osVersion: context.osVersion,
        platform: "macOS",
      )
    }
  }

  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(self)
  }
}

public struct AnalyticsContext: Equatable, Sendable {
  public var appVersion: String
  public var osVersion: String
  public var architecture: String

  public init(appVersion: String, osVersion: String, architecture: String) {
    self.appVersion = appVersion
    self.osVersion = osVersion
    self.architecture = architecture
  }

  public static let runningVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"

  public static var current: AnalyticsContext {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    return AnalyticsContext(
      appVersion: runningVersion,
      osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
      architecture: architecture,
    )
  }
}
