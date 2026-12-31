import Foundation
import LensCoreKit
import LensMCPProtocol
import os

@MainActor
struct CoreConnector {
  var register: @MainActor () throws -> Void
  var wake: @MainActor () async -> Bool
  var restart: @MainActor () async -> Bool
  var reregister: @MainActor () async -> Bool
  var connect: @MainActor () async throws(RemoteCoreClient.ConnectError) -> RemoteCoreClient
  var connectStore: @MainActor () -> StoreChannel? = { nil }
  var bundledBuild: @MainActor () -> String
  var startedBuild: @MainActor () -> String?
  var setStartedBuild: @MainActor (String) -> Void
  var reregisteredBuild: @MainActor () -> String?
  var setReregisteredBuild: @MainActor (String) -> Void
  var waits: [Duration] = [.milliseconds(150), .milliseconds(300), .milliseconds(600), .seconds(1), .seconds(2)]

  private static let log: Logger = .init(subsystem: "com.whitehyun.Lens", category: "CoreConnector")

  func connectToCore() async -> RemoteCoreClient? {
    do {
      try register()
    } catch {
      Self.log.notice("Couldn't register Lens's core; running it in the app: \(error, privacy: .public)")
      return nil
    }
    let build = bundledBuild()
    if let remote = await connectAtLaunch(build: build) {
      return remote
    }
    guard reregisteredBuild() != build else { return nil }
    setReregisteredBuild(build)
    Self.log.notice("Lens's core didn't start; registering it again from this bundle")
    // launchd: starts a newly registered agent itself, and a restart now delays the next start by ten seconds.
    guard await reregister() else { return nil }
    setStartedBuild(build)
    _ = await wake()
    return await connectWaiting(restartingOnMismatch: false)
  }

  private func connectAtLaunch(build: String) async -> RemoteCoreClient? {
    if startedBuild() != build {
      guard await restart() else { return nil }
      setStartedBuild(build)
      return await connectWaiting(restartingOnMismatch: false)
    }
    return await reconnectToCore()
  }

  func reconnectToCore() async -> RemoteCoreClient? {
    do {
      return try await connect()
    } catch .unreachable {
      guard await wake() else {
        Self.log.notice("Lens's core didn't start; running it in the app")
        return nil
      }
      return await connectWaiting(restartingOnMismatch: true)
    } catch .incompatible, .noWelcome {
      guard await restart() else { return nil }
      return await connectWaiting(restartingOnMismatch: false)
    } catch {
      Self.log.notice("Lens's core turned the app away: \(String(describing: error), privacy: .public)")
      return nil
    }
  }

  private func connectWaiting(restartingOnMismatch: Bool) async -> RemoteCoreClient? {
    for wait in waits {
      try? await Task.sleep(for: wait)
      do {
        return try await connect()
      } catch .unreachable {
        continue
      } catch .incompatible, .noWelcome {
        guard restartingOnMismatch, await restart() else { return nil }
        return await connectWaiting(restartingOnMismatch: false)
      } catch {
        Self.log.notice("Lens's core turned the app away: \(String(describing: error), privacy: .public)")
        return nil
      }
    }
    Self.log.notice("Lens's core didn't answer; running it in the app")
    return nil
  }
}

extension CoreConnector {
  private static let startedBuildKey = "core.startedBuild"
  private static let ownsDatabaseKey: String = LensPreferences.coreOwnsDatabaseKey

  static var coreOwnsDatabase: Bool {
    coreOwnsDatabase(in: .standard)
  }

  static func coreOwnsDatabase(in defaults: UserDefaults) -> Bool {
    defaults.object(forKey: ownsDatabaseKey) as? Bool ?? true
  }

  private static let reregisteredBuildKey = "core.reregisteredBuild"

  static var live: CoreConnector {
    CoreConnector(
      register: { try CoreAgent.register() },
      wake: { await CoreAgent.wake() },
      restart: { await CoreAgent.restart() },
      reregister: { await CoreAgent.reregister() },
      connect: { () async throws(RemoteCoreClient.ConnectError) in
        try await RemoteCoreClient.connect(appVersion: AccountInstallation.currentAppVersion())
      },
      connectStore: {
        guard coreOwnsDatabase else { return nil }
        return try? StoreChannel.connect(appVersion: AccountInstallation.currentAppVersion())
      },
      bundledBuild: { CoreAgent.bundledBuild() },
      startedBuild: { UserDefaults.standard.string(forKey: startedBuildKey) },
      setStartedBuild: { UserDefaults.standard.set($0, forKey: startedBuildKey) },
      reregisteredBuild: { UserDefaults.standard.string(forKey: reregisteredBuildKey) },
      setReregisteredBuild: { UserDefaults.standard.set($0, forKey: reregisteredBuildKey) },
    )
  }
}
