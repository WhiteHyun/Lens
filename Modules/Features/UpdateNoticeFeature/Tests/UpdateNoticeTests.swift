import ComposableArchitecture
import Foundation
import Testing
import UpdateNoticeFeature
import UpdaterClient

@MainActor
struct UpdateNoticeTests {
  private static let ready: AvailableUpdate = .init(version: "1.3.0", isReadyToInstall: true)

  @Test
  func `the notice follows the updater and reads the saved preferences`() async {
    let (updates, updatesContinuation) = AsyncStream.makeStream(of: AvailableUpdate?.self)
    let (preferences, preferencesContinuation) = AsyncStream.makeStream(of: UpdatePreferences.self)
    let saved = UpdatePreferences(checksAutomatically: true, downloadsAutomatically: true)
    let store = TestStore(initialState: UpdateNotice.State()) { UpdateNotice() } withDependencies: {
      $0.updater.preferences = { saved }
      $0.updater.availableUpdates = { updates }
      $0.updater.preferenceChanges = { preferences }
    }

    let task = await store.send(.task) { $0.preferences = saved }
    #expect(store.state.updatesAutomatically)

    updatesContinuation.yield(Self.ready)
    await store.receive(\.updateChanged) { $0.update = Self.ready }

    let manual = UpdatePreferences(checksAutomatically: true, downloadsAutomatically: false)
    preferencesContinuation.yield(manual)
    await store.receive(\.preferencesChanged) { $0.preferences = manual }
    #expect(!store.state.updatesAutomatically)

    await task.cancel()
  }

  @Test
  func `an update that goes away closes the notice`() async {
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    initial.isExpanded = true
    initial.confirmsStoppingRecording = true
    let store = TestStore(initialState: initial) { UpdateNotice() }

    await store.send(.updateChanged(nil)) {
      $0.update = nil
      $0.isExpanded = false
      $0.confirmsStoppingRecording = false
    }
  }

  @Test
  func `turning Automatic Updates on also turns checking on`() async {
    let saved = LockIsolated<[UpdatePreferences]>([])
    var initial = UpdateNotice.State()
    initial.preferences = UpdatePreferences(checksAutomatically: false, downloadsAutomatically: false)
    let store = TestStore(initialState: initial) { UpdateNotice() } withDependencies: {
      $0.updater.setPreferences = { preferences in saved.withValue { $0.append(preferences) } }
    }

    await store.send(.automaticUpdatesToggled(true)) {
      $0.preferences = UpdatePreferences(checksAutomatically: true, downloadsAutomatically: true)
    }
    await store.finish()

    await store.send(.automaticUpdatesToggled(false)) {
      $0.preferences = UpdatePreferences(checksAutomatically: true, downloadsAutomatically: false)
    }
    await store.finish()
    #expect(saved.value == [
      UpdatePreferences(checksAutomatically: true, downloadsAutomatically: true),
      UpdatePreferences(checksAutomatically: true, downloadsAutomatically: false),
    ])
  }

  @Test
  func `the button installs without asking when nothing is being recorded`() async {
    let asked = LockIsolated<[Bool]>([])
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    let store = TestStore(initialState: initial) { UpdateNotice() } withDependencies: {
      $0.updater.installUpdate = { stopsRecording in
        asked.withValue { $0.append(stopsRecording) }
        return .started
      }
    }

    await store.send(.installButtonTapped) { $0.isInstalling = true }
    await store.receive(\.installFinished) { $0.isInstalling = false }
    #expect(asked.value == [false])
  }

  @Test
  func `a second press waits for the first to be answered`() async {
    let asked = LockIsolated(0)
    let (answers, answer) = AsyncStream.makeStream(of: UpdateInstallStart.self)
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    let store = TestStore(initialState: initial) { UpdateNotice() } withDependencies: {
      $0.updater.installUpdate = { _ in
        asked.withValue { $0 += 1 }
        for await start in answers {
          return start
        }
        return .started
      }
    }

    await store.send(.installButtonTapped) { $0.isInstalling = true }
    await store.send(.installButtonTapped)
    answer.yield(.started)
    await store.receive(\.installFinished) { $0.isInstalling = false }
    #expect(asked.value == 1)
  }

  @Test
  func `an answer that comes after the update went away asks nothing`() async {
    let (answers, answer) = AsyncStream.makeStream(of: UpdateInstallStart.self)
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    let store = TestStore(initialState: initial) { UpdateNotice() } withDependencies: {
      $0.updater.installUpdate = { _ in
        for await start in answers {
          return start
        }
        return .started
      }
    }

    await store.send(.installButtonTapped) { $0.isInstalling = true }
    await store.send(.updateChanged(nil)) { $0.update = nil }
    answer.yield(.recordingInProgress)
    await store.receive(\.installFinished) { $0.isInstalling = false }
  }

  @Test
  func `a recording is asked about first, and stopped only on a yes`() async {
    let asked = LockIsolated<[Bool]>([])
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    let store = TestStore(initialState: initial) { UpdateNotice() } withDependencies: {
      $0.updater.installUpdate = { stopsRecording in
        asked.withValue { $0.append(stopsRecording) }
        return stopsRecording ? .started : .recordingInProgress
      }
    }

    await store.send(.installButtonTapped) { $0.isInstalling = true }
    await store.receive(\.installFinished) {
      $0.isInstalling = false
      $0.confirmsStoppingRecording = true
    }
    #expect(asked.value == [false])

    await store.send(.stopRecordingConfirmed) {
      $0.confirmsStoppingRecording = false
      $0.isInstalling = true
    }
    await store.receive(\.installFinished) { $0.isInstalling = false }
    #expect(asked.value == [false, true])
  }

  @Test
  func `the pointer opens and closes the notice`() async {
    var initial = UpdateNotice.State()
    initial.update = Self.ready
    let store = TestStore(initialState: initial) { UpdateNotice() }

    await store.send(.expansionChanged(true)) { $0.isExpanded = true }
    await store.send(.expansionChanged(false)) { $0.isExpanded = false }
  }
}
