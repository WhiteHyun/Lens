import Foundation

public struct AgentSkillInstaller: Sendable {
  public enum Client: String, CaseIterable, Sendable {
    case claudeCode
    case codex

    var skillsFolder: String {
      switch self {
      case .claudeCode: ".claude/skills"
      case .codex: ".codex/skills"
      }
    }
  }

  public enum State: Equatable, Sendable {
    case notInstalled
    case installed
    case outdated
  }

  public static let skillName = "lens"

  public static var bundledSkill: String? {
    Bundle.module.url(forResource: "SKILL", withExtension: "md")
      .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
  }

  public let home: URL
  public let skill: String

  public init(home: URL, skill: String) {
    self.home = home
    self.skill = skill
  }

  public func destination(for client: Client) -> URL {
    home
      .appendingPathComponent(client.skillsFolder, isDirectory: true)
      .appendingPathComponent(Self.skillName, isDirectory: true)
      .appendingPathComponent("SKILL.md")
  }

  public func state(for client: Client) -> State {
    guard let installed = try? String(contentsOf: destination(for: client), encoding: .utf8) else {
      return .notInstalled
    }
    return installed == skill ? .installed : .outdated
  }

  public func install(for client: Client) throws {
    let file = destination(for: client)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(skill.utf8).write(to: file, options: .atomic)
  }
}
