import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient

@Reducer
public struct RuleDevicePicker {
  @ObservableState
  public struct State: Equatable {
    public let item: RuleTree.Item
    public var chosen: [RuleDevice]?
    public var choices: RuleDeviceChoices
    public var showsShutdown = false
    public let keepsLimit: Bool
    var saved: [RuleDevice]?
    var heard: [RuleDevice]?
    var savesUnderWay = 0

    public init(
      item: RuleTree.Item,
      chosen: [RuleDevice]?,
      choices: RuleDeviceChoices = .init(),
      keepsLimit: Bool = false,
    ) {
      self.item = item
      self.chosen = chosen
      self.choices = choices
      self.keepsLimit = keepsLimit
      saved = chosen
      heard = chosen
      showsShutdown = !stopped(since: .init(), in: choices).isEmpty
    }

    func stopped(since before: RuleDeviceChoices, in choices: RuleDeviceChoices) -> [RuleDevice] {
      let known = Set(before.shutdown.map(\.id))
      return choices.shutdown.filter { self[isChosen: $0] && !known.contains($0.id) }
    }

    public var isAnyDevice: Bool {
      get { chosen == nil }
      set {
        if newValue, !keepsLimit {
          chosen = nil
        }
      }
    }

    public subscript(isChosen device: RuleDevice) -> Bool {
      get { chosen?.contains { $0.id == device.id } ?? false }
      set {
        guard newValue != self[isChosen: device] else { return }
        var devices = (chosen ?? []).filter { !choices.isGone($0) }
        if newValue {
          devices.append(device)
        } else {
          devices.removeAll { $0.id == device.id }
        }
        chosen = devices.isEmpty && !keepsLimit ? nil : devices
      }
    }

    public var runningSimulators: [RuleDevice] {
      guard choices.hasLoaded else { return choices.booted }
      let listed = Set((choices.booted + choices.shutdown).map(\.id))
      return choices.booted + (chosen ?? []).filter {
        $0.simulator != nil && !listed.contains($0.id) && !choices.isGone($0)
      }
    }

    public var remoteDevices: [RuleDevice] {
      let listed = Set(choices.remote.map(\.id))
      return choices.remote + (chosen ?? []).filter { $0.simulator == nil && !listed.contains($0.id) }
    }

    public mutating func follow(_ tree: RuleTree) {
      guard tree.contains(item) else { return }
      let devices = tree.ownDevices(of: item)
      guard heard != devices else { return }
      heard = devices
      saved = devices
      if savesUnderWay == 0 {
        chosen = devices
      }
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case choicesLoaded(RuleDeviceChoices)
    case saved([RuleDevice]?, succeeded: Bool)
    case shutdownDisclosureTapped
    case task
  }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.rules) var rules

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.chosen) { _, chosen in
        Reduce { state, _ in
          state.savesUnderWay += 1
          return .run { [rules, item = state.item] send in
            let succeeded = await rules.setDevices(chosen, item)
            await send(.saved(chosen, succeeded: succeeded))
          }
        }
      }
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .choicesLoaded(choices):
        guard state.choices != choices else { return .none }
        if !state.stopped(since: state.choices, in: choices).isEmpty {
          state.showsShutdown = true
        }
        state.choices = choices
        return .none

      case let .saved(devices, succeeded):
        state.savesUnderWay -= 1
        if succeeded {
          state.saved = devices
        } else if state.savesUnderWay == 0 {
          state.chosen = state.saved
        }
        return .none

      case .shutdownDisclosureTapped:
        state.showsShutdown.toggle()
        return .none

      case .task:
        return .run { [clock, rules] send in
          while !Task.isCancelled {
            await send(.choicesLoaded(rules.deviceChoices()))
            try await clock.sleep(for: .seconds(2))
          }
        }
      }
    }
  }
}
