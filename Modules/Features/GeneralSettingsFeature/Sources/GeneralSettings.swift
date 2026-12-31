import ComposableArchitecture
import Foundation
import UpdaterClient

@Reducer
public struct GeneralSettings {
  @ObservableState
  public struct State: Equatable {
    public var updates: UpdatePreferences = .init()

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case preferencesChanged(UpdatePreferences)
    case task
  }

  @Dependency(\.updater) var updater

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.updates) { _, updates in
        Reduce { _, _ in
          .run { [updater] _ in await updater.setPreferences(updates) }
        }
      }
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .preferencesChanged(preferences):
        state.updates = preferences
        return .none

      case .task:
        state.updates = updater.preferences()
        return .run { [updater] send in
          for await preferences in await updater.preferenceChanges() {
            await send(.preferencesChanged(preferences))
          }
        }
      }
    }
  }
}
