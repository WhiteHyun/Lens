import Dependencies
import DependenciesMacros
import Foundation

public struct UpdatePreferences: Equatable, Sendable {
  public var checksAutomatically: Bool
  public var downloadsAutomatically: Bool

  public var updatesAutomatically: Bool {
    get { checksAutomatically && downloadsAutomatically }
    set {
      downloadsAutomatically = newValue
      if newValue {
        checksAutomatically = true
      }
    }
  }

  public init(checksAutomatically: Bool = true, downloadsAutomatically: Bool = false) {
    self.checksAutomatically = checksAutomatically
    self.downloadsAutomatically = downloadsAutomatically
  }
}

public struct AvailableUpdate: Equatable, Sendable {
  public var version: String
  public var isReadyToInstall: Bool

  public init(version: String, isReadyToInstall: Bool) {
    self.version = version
    self.isReadyToInstall = isReadyToInstall
  }
}

public enum UpdateInstallStart: Equatable, Sendable {
  case started
  case recordingInProgress
}

@DependencyClient
public struct UpdaterClient: Sendable {
  public var preferences: @Sendable () -> UpdatePreferences = { UpdatePreferences() }
  public var setPreferences: @MainActor @Sendable (_ preferences: UpdatePreferences) -> Void
  public var preferenceChanges: @Sendable () async -> AsyncStream<UpdatePreferences> = { AsyncStream { $0.finish() } }
  public var availableUpdates: @Sendable () async -> AsyncStream<AvailableUpdate?> = { AsyncStream { $0.finish() } }
  public var installUpdate: @MainActor @Sendable (_ stopsRecording: Bool) async -> UpdateInstallStart = { _ in .started }
}

extension UpdaterClient: TestDependencyKey {
  public static let testValue: UpdaterClient = .init()
}

extension DependencyValues {
  public var updater: UpdaterClient {
    get { self[UpdaterClient.self] }
    set { self[UpdaterClient.self] = newValue }
  }
}
