import ComposableArchitecture
import GeneralSettingsFeature
import Testing
import UpdaterClient

@MainActor
struct GeneralSettingsTests {
  @Test
  func `the tab shows the saved update preferences and follows changes made elsewhere`() async {
    let (changes, continuation) = AsyncStream.makeStream(of: UpdatePreferences.self)
    let store = TestStore(initialState: GeneralSettings.State()) { GeneralSettings() } withDependencies: {
      $0.updater.preferences = { UpdatePreferences(checksAutomatically: false, downloadsAutomatically: false) }
      $0.updater.preferenceChanges = { changes }
    }

    let task = await store.send(.task) {
      $0.updates = UpdatePreferences(checksAutomatically: false, downloadsAutomatically: false)
    }

    let automatic = UpdatePreferences(checksAutomatically: true, downloadsAutomatically: true)
    continuation.yield(automatic)
    await store.receive(\.preferencesChanged) { $0.updates = automatic }

    await task.cancel()
  }

  @Test
  func `changing a toggle saves the preferences`() async {
    let saved = LockIsolated<[UpdatePreferences]>([])
    let store = TestStore(initialState: GeneralSettings.State()) { GeneralSettings() } withDependencies: {
      $0.updater.setPreferences = { preferences in saved.withValue { $0.append(preferences) } }
    }

    await store.send(.binding(.set(\.updates.downloadsAutomatically, true))) {
      $0.updates.downloadsAutomatically = true
    }
    await store.finish()
    #expect(saved.value == [UpdatePreferences(checksAutomatically: true, downloadsAutomatically: true)])
  }
}
