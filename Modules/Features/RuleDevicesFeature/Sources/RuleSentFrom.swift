import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient

@Reducer
public struct RuleSentFrom {
  @ObservableState
  public struct State: Equatable {
    public let ruleID: UUID
    public let keepsLimit: Bool
    public internal(set) var devices: [RuleDevice]?
    public internal(set) var folder: RuleTree.Folder?
    public internal(set) var choices: RuleDeviceChoices = .init()
    @Presents public var picker: RuleDevicePicker.State?
    var heard: Heard?

    struct Heard: Equatable {
      var folder: RuleTree.Folder?
      var isSaved: Bool
      var devices: [RuleDevice]?
    }

    public init(ruleID: UUID, keepsLimit: Bool = false) {
      self.ruleID = ruleID
      self.keepsLimit = keepsLimit
    }

    public var canChoose: Bool {
      !keepsLimit || applied != nil
    }

    public var applied: [RuleDevice]? {
      if let picker {
        return picker.chosen
      }
      return folder.map(\.devices) ?? devices
    }

    public var needsChoice: Bool {
      choices.needsChoice(applied)
    }

    public mutating func follow(_ tree: RuleTree) {
      let item = RuleTree.Item.rule(ruleID)
      let heard = Heard(
        folder: tree.folderChoosingDevices(above: item),
        isSaved: tree.contains(item),
        devices: tree.ownDevices(of: item),
      )
      guard var picker else { return show(heard) }
      picker.follow(tree)
      if picker != self.picker {
        self.picker = picker
      }
      if self.heard != heard {
        self.heard = heard
      }
    }

    mutating func listCloses() {
      if let heard, picker?.heard == picker?.chosen {
        show(heard)
      }
      heard = nil
    }

    private mutating func show(_ heard: Heard) {
      if folder != heard.folder {
        folder = heard.folder
      }
      if heard.isSaved, devices != heard.devices {
        devices = heard.devices
      }
    }
  }

  public enum Action: Equatable {
    case chooseTapped
    case choicesLoaded(RuleDeviceChoices)
    case picker(PresentationAction<RuleDevicePicker.Action>)
    case task
  }

  @Dependency(\.rules) var rules

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .chooseTapped:
        guard state.canChoose else { return .none }
        state.picker = RuleDevicePicker.State(
          item: state.folder.map { .folder($0.id) } ?? .rule(state.ruleID),
          chosen: state.folder.map(\.devices) ?? state.devices,
          choices: state.choices,
          keepsLimit: state.keepsLimit,
        )
        return .none

      case let .choicesLoaded(choices), let .picker(.presented(.choicesLoaded(choices))):
        if state.choices != choices {
          state.choices = choices
        }
        return .none

      case .picker(.dismiss):
        state.listCloses()
        return .none

      case .picker:
        return .none

      case .task:
        return .run { [rules] send in
          await send(.choicesLoaded(rules.deviceChoices()))
        }
      }
    }
    .ifLet(\.$picker, action: \.picker) {
      RuleDevicePicker()
    }
    .onChange(of: \.picker?.chosen) { _, _ in
      Reduce { state, _ in
        guard let picker = state.picker else { return .none }
        if state.folder == nil {
          state.devices = picker.chosen
        } else {
          state.folder?.devices = picker.chosen
        }
        return .none
      }
    }
  }
}
