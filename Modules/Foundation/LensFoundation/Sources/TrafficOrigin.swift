import Foundation
import ProxyEngine

public nonisolated enum TrafficOrigin: String, CaseIterable {
  case lens
  case macOSSafari
  case macOSApp
  case iOSSafari
  case iOSDevice
  case iOSSimulator
  case androidDevice
  case androidEmulator
  case nativeApp
  case bot
  case unknown

  public var displayName: String {
    switch self {
    case .lens: "Lens"
    case .macOSSafari: "macOS Safari"
    case .macOSApp: "macOS App"
    case .iOSSafari: "iOS Safari"
    case .iOSDevice: "iOS Device"
    case .iOSSimulator: "iOS Sim"
    case .androidDevice: "Android"
    case .androidEmulator: "Android Emulator"
    case .nativeApp: "Native App"
    case .bot: "Bot"
    case .unknown: "—"
    }
  }

  public var symbolName: String {
    switch self {
    case .lens: "paperplane"
    case .macOSSafari, .macOSApp: "macbook"
    case .iOSSafari, .iOSDevice: "iphone"
    case .iOSSimulator: "iphone.gen3.badge.play"
    case .androidDevice, .androidEmulator: "smartphone"
    case .nativeApp: "app.dashed"
    case .bot: "ant"
    case .unknown: "questionmark.circle"
    }
  }

  public static var platformHintHeaderNames: Set<String> {
    ClientPlatform.hintHeaderNames
  }

  public static func classify(_ transaction: HttpTransaction) -> TrafficOrigin {
    if transaction.isSentByLens {
      return .lens
    }
    if transaction.clientApp?.simulator != nil {
      return .iOSSimulator
    }
    return classify(headers: transaction.requestHeaders, clientAddress: transaction.clientAddress)
  }

  public static func classify(
    headers: [(String, String)],
    clientAddress: String?,
  ) -> TrafficOrigin {
    if let hinted = classifyFromPlatformHint(headers: headers, clientAddress: clientAddress) {
      return hinted
    }

    let userAgent = headers
      .first { $0.0.lowercased() == "user-agent" }?
      .1
      .lowercased()

    return classify(userAgent: userAgent, clientAddress: clientAddress)
  }

  public static func classifyFromPlatformHint(
    headers: [(String, String)],
    clientAddress: String?,
  ) -> TrafficOrigin? {
    switch ClientPlatform.hinted(headers: headers) {
    case .iPhone, .iPad:
      isLoopbackAddress(clientAddress) ? .iOSSimulator : .iOSDevice
    case .mac:
      .macOSApp
    case .android:
      isLoopbackAddress(clientAddress) ? .androidEmulator : .androidDevice
    case .windows, .linux, .apple, nil:
      nil
    }
  }

  public static func classify(
    userAgent: String?,
    clientAddress: String?,
  ) -> TrafficOrigin {
    guard let userAgent, !userAgent.isEmpty else {
      return .unknown
    }

    if userAgent.contains("bot/") || userAgent.contains("crawler") || userAgent.contains("spider/") {
      return .bot
    }

    let looksLikeSafari = userAgent.contains("safari/")
      && !userAgent.contains("chrome/")
      && !userAgent.contains("edg/")
      && !userAgent.contains("opr/")
      && !userAgent.contains("firefox/")

    let isLoopback = isLoopbackAddress(clientAddress)

    switch ClientPlatform.detect(userAgent: userAgent) {
    case .iPhone, .iPad:
      if isLoopback {
        return .iOSSimulator
      }
      return looksLikeSafari ? .iOSSafari : .iOSDevice

    case .android:
      return isLoopback ? .androidEmulator : .androidDevice

    case .mac:
      return looksLikeSafari ? .macOSSafari : .macOSApp

    case .apple:
      return .nativeApp

    case .windows, .linux, nil:
      return .unknown
    }
  }

  public static func isLoopbackAddress(_ address: String?) -> Bool {
    TrafficClientID.isLoopback(address)
  }
}
