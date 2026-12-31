import ComposableArchitecture
import CoreGraphics
import Foundation
import LensFoundation

@Reducer
public struct CommandBarFeature {
  @ObservableState
  public struct State: Equatable {
    public var isPresented = false
    public var query = ""
    public var commands: [Command] = []
    public var selection: Command.ID?
    var opening = 0
    var pointer: RestingPointer = .init()
    @Shared(.appStorage("commandBarRecents")) public var recents: [String] = []
    var shownRecents: [String] = []

    public init() {
    }

    public var sections: [CommandSection] {
      CommandMatcher.sections(for: query, in: commands, recents: shownRecents)
    }

    public var results: [Command] {
      sections.flatMap(\.commands)
    }

    fileprivate mutating func selectFirst() {
      selection = results.first?.id
    }

    fileprivate mutating func queryChanged() {
      selectFirst()
      pointer.rest()
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case commandsProvided
    case toggleButtonTapped
    case dismissed
    case moveSelection(SelectionDirection)
    case pointerMoved(CGPoint, over: Command.ID?)
    case resultsScrolled
    case textComposed(String)
    case returnKeyPressed
    case commandTapped(Command.ID)
  }

  @Dependency(\.commandBar) var commandBar: CommandBarClient

  public init() {
  }

  private func run(_ id: Command.ID, state: inout State) -> Effect<Action> {
    guard state.commands.contains(where: { $0.id == id }) else { return .none }
    state.$recents.withLock { $0 = CommandMatcher.recording(id, in: $0) }
    state.isPresented = false
    return .run { [commandBar] _ in
      await commandBar.returnKeyboard(beforeCommand: true)
      await commandBar.run(id)
    }
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.query) { _, _ in
        Reduce { state, _ in
          guard state.isPresented else { return .none }
          state.queryChanged()
          return .none
        }
      }
    Reduce { state, action in
      guard state.isPresented || action == .toggleButtonTapped else { return .none }
      switch action {
      case .binding:
        return .none

      case .commandsProvided:
        state.commands = commandBar.commands()
        state.pointer.rest()
        if !state.results.contains(where: { $0.id == state.selection }) {
          state.selectFirst()
        }
        return .none

      case .toggleButtonTapped:
        if state.isPresented {
          return .send(.dismissed)
        }
        state.isPresented = true
        state.opening += 1
        state.query = ""
        state.commands = commandBar.commands()
        state.shownRecents = state.recents
        state.selectFirst()
        state.pointer = RestingPointer()
        return .none

      case .dismissed:
        state.isPresented = false
        return .run { [commandBar] _ in await commandBar.returnKeyboard(beforeCommand: false) }

      case let .moveSelection(direction):
        state.pointer.rest()
        guard let next = direction.next(after: state.selection, in: state.results.map(\.id)) else { return .none }
        state.selection = next
        return .none

      case let .pointerMoved(location, id):
        guard state.pointer.move(to: location), let id, state.selection != id else { return .none }
        state.selection = id
        return .none

      case .resultsScrolled:
        state.pointer.rest()
        return .none

      case let .textComposed(text):
        guard
          text != state.query,
          !CommandMatcher.sections(for: text, in: state.commands, recents: state.shownRecents).isEmpty
        else { return .none }
        state.query = text
        state.queryChanged()
        return .none

      case .returnKeyPressed:
        guard let id = state.selection else { return .none }
        return run(id, state: &state)

      case let .commandTapped(id):
        return run(id, state: &state)
      }
    }
  }
}
