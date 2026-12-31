import Dependencies
import DependenciesMacros

@DependencyClient
public struct CommandBarClient: Sendable {
  public var commands: @Sendable () -> [Command] = { [] }
  public var run: @MainActor @Sendable (_ id: Command.ID) async -> Void
  public var returnKeyboard: @MainActor @Sendable (_ beforeCommand: Bool) async -> Void
}

extension CommandBarClient: TestDependencyKey {
  public static let testValue: CommandBarClient = .init()
}

extension DependencyValues {
  public var commandBar: CommandBarClient {
    get { self[CommandBarClient.self] }
    set { self[CommandBarClient.self] = newValue }
  }
}
