import Dependencies
import DependenciesMacros
import Foundation
import ProxyEngine

@DependencyClient
public struct ProxyConfigClient: Sendable {
  public var load: @MainActor @Sendable () -> ProxyConfiguration = { ProxyConfiguration() }
  public var save: @MainActor @Sendable (ProxyConfiguration) -> Void
  public var inspectedHosts: @Sendable () async -> AsyncStream<[String]> = { AsyncStream { $0.finish() } }
  public var apply: @MainActor @Sendable () async -> String?
  public var advertisedEndpoints: @Sendable () async -> AsyncStream<ProxyEndpoint> = { AsyncStream { $0.finish() } }
  public var allowedDeviceCounts: @Sendable () async -> AsyncStream<Int> = { AsyncStream { $0.finish() } }
  public var forgetDevices: @MainActor @Sendable () -> Void
}

extension ProxyConfigClient: TestDependencyKey {
  public static let testValue: ProxyConfigClient = .init()
}

extension DependencyValues {
  public var proxyConfig: ProxyConfigClient {
    get { self[ProxyConfigClient.self] }
    set { self[ProxyConfigClient.self] = newValue }
  }
}
