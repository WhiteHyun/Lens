import ComposableArchitecture
import Foundation
import UpdaterClient

@Reducer
public struct UpdateNotice {
  @ObservableState
  public struct State: Equatable {
    public var update: AvailableUpdate?
    public var preferences: UpdatePreferences = .init()
    public var isExpanded = false
    public var confirmsStoppingRecording = false
    public var isInstalling = false

    public init() {
    }

    public var updatesAutomatically: Bool {
      preferences.updatesAutomatically
    }
  }

  public enum Action: BindableAction, Equatable {
    case automaticUpdatesToggled(Bool)
    case binding(BindingAction<State>)
    case expansionChanged(Bool)
    case installButtonTapped
    case installFinished(UpdateInstallStart)
    case preferencesChanged(UpdatePreferences)
    case stopRecordingConfirmed
    case task
    case updateChanged(AvailableUpdate?)
  }

  @Dependency(\.updater) var updater

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case let .automaticUpdatesToggled(isOn):
        guard isOn != state.updatesAutomatically else { return .none }
        state.preferences.updatesAutomatically = isOn
        return .run { [updater, preferences = state.preferences] _ in
          await updater.setPreferences(preferences)
        }

      case .binding:
        return .none

      case let .expansionChanged(isExpanded):
        state.isExpanded = isExpanded
        return .none

      case .installButtonTapped:
        return install(stopsRecording: false, state: &state)

      case let .installFinished(start):
        state.isInstalling = false
        state.confirmsStoppingRecording = start == .recordingInProgress && state.update != nil
        return .none

      case let .preferencesChanged(preferences):
        state.preferences = preferences
        return .none

      case .stopRecordingConfirmed:
        state.confirmsStoppingRecording = false
        return install(stopsRecording: true, state: &state)

      case .task:
        state.preferences = updater.preferences()
        return .merge(
          .run { [updater] send in
            for await update in await updater.availableUpdates() {
              await send(.updateChanged(update))
            }
          },
          .run { [updater] send in
            for await preferences in await updater.preferenceChanges() {
              await send(.preferencesChanged(preferences))
            }
          },
        )

      case let .updateChanged(update):
        state.update = update
        if update == nil {
          state.isExpanded = false
          state.confirmsStoppingRecording = false
        }
        return .none
      }
    }
  }

  private func install(stopsRecording: Bool, state: inout State) -> Effect<Action> {
    guard !state.isInstalling else { return .none }
    state.isInstalling = true
    return .run { [updater] send in
      await send(.installFinished(updater.installUpdate(stopsRecording)))
    }
  }
}
