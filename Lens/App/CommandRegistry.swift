import CommandBarFeature
import Foundation

struct AppCommand {
  let command: Command
  let run: @MainActor () async -> Void
}

@MainActor
final class CommandRegistry {
  private var providers: [String: () -> [AppCommand]] = [:]
  private var handlers: [Command.ID: @MainActor () async -> Void] = [:]

  func provide(_ owner: String, _ commands: @escaping () -> [AppCommand]) {
    providers[owner] = commands
  }

  func removeProvider(_ owner: String) {
    providers[owner] = nil
  }

  func commands() -> [Command] {
    let available = providers.keys.sorted().flatMap { providers[$0]?() ?? [] }
    handlers = Dictionary(available.map { ($0.command.id, $0.run) }) { first, _ in first }
    return available.map(\.command)
  }

  func run(_ id: Command.ID) async {
    await handlers[id]?()
  }

  func client(returnKeyboard: @escaping @MainActor @Sendable (_ beforeCommand: Bool) async -> Void) -> CommandBarClient {
    CommandBarClient(
      commands: { [weak self] in MainActor.assumeIsolated { self?.commands() ?? [] } },
      run: { [weak self] id in await self?.run(id) },
      returnKeyboard: returnKeyboard,
    )
  }
}
