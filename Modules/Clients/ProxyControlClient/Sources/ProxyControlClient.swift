import Dependencies
import DependenciesMacros
import Foundation
import Sharing

public enum ProxyStatus: Equatable, Sendable {
  case stopped
  case starting
  case running
}

extension SharedKey where Self == InMemoryKey<ProxyStatus>.Default {
  public static var proxyStatus: Self {
    Self[.inMemory("proxyStatus"), default: .stopped]
  }
}

@DependencyClient
public struct ProxyControlClient: Sendable {
  public var start: @MainActor @Sendable () async -> String?
}

extension ProxyControlClient: TestDependencyKey {
  public static let testValue: ProxyControlClient = .init()
}

extension DependencyValues {
  public var proxyControl: ProxyControlClient {
    get { self[ProxyControlClient.self] }
    set { self[ProxyControlClient.self] = newValue }
  }
}
