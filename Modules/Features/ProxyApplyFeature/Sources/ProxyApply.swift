import AlertUI
import ButtonsUI
import ComposableArchitecture
import LensFoundation
import ProxyConfigClient
import ProxyControlClient
import Sharing
import SwiftUI

@Reducer
public struct ProxyApply {
  @ObservableState
  public struct State: Equatable {
    public var isApplying = false
    public var isRestart = false
    public var error: String?

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case buttonTapped(isProxyRunning: Bool)
    case errorDismissed
    case finished(error: String?)
  }

  @Dependency(\.proxyConfig) var proxyConfig

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .buttonTapped(isProxyRunning):
        guard !state.isApplying else { return .none }
        state.isApplying = true
        state.isRestart = isProxyRunning
        return .run { [proxyConfig] send in
          await send(.finished(error: proxyConfig.apply()))
        }

      case .errorDismissed:
        state.error = nil
        return .none

      case let .finished(error):
        state.isApplying = false
        state.error = error
        return .none
      }
    }
  }
}

public struct ProxyApplyButton: View {
  @Bindable var store: StoreOf<ProxyApply>
  @SharedReader(.proxyStatus) private var proxyStatus
  @State private var feedback: WorkFeedback = .init()

  public init(store: StoreOf<ProxyApply>) {
    self.store = store
  }

  public var body: some View {
    Button { store.send(.buttonTapped(isProxyRunning: isProxyRunning)) } label: { label }
      .allowsWindowActivationEvents(false)
      .onChange(of: store.isApplying) { applyingChanged() }
      .lensAlert(
        isPresented: $store.error.isPresented,
        title: "Proxy Configuration Failed",
        verbatimMessage: { store.error ?? "" },
        onPrimary: { store.send(.errorDismissed) },
      )
  }

  private var isProxyRunning: Bool {
    proxyStatus == .running
  }

  private var label: some View {
    let isRestart = store.isApplying ? store.isRestart : isProxyRunning
    return WorkLabel(
      isRestart ? "Apply & Restart Proxy" : "Start Proxy",
      working: isRestart ? "Restarting…" : "Starting…",
      phase: store.isApplying ? .working : feedback.phase,
    )
  }

  private func applyingChanged() {
    if !store.isApplying, store.error == nil {
      feedback.finished()
    }
  }
}
