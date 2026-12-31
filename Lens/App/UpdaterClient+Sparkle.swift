import Sparkle
import UpdaterClient

extension UpdaterClient {
  static func sparkle(_ owner: WeakAppState) -> UpdaterClient {
    UpdaterClient(
      preferences: {
        MainActor.assumeIsolated { UpdateCenter.shared.readPreferences() }
      },
      setPreferences: { UpdateCenter.shared.setPreferences($0) },
      preferenceChanges: {
        await observedValues { UpdateCenter.shared.preferences }
      },
      availableUpdates: {
        await observedValues { UpdateCenter.shared.available }
      },
      installUpdate: { stopsRecording in
        await UpdateCenter.shared.install(stopsRecording: stopsRecording, appState: owner.appState)
      },
    )
  }
}
