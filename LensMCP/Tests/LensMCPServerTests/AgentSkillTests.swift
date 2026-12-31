import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct AgentSkillTests {
  private func temporaryHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("lens-skill-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
  }

  @Test
  func `installs the skill into each client's skill folder`() throws {
    let home = try temporaryHome()
    let installer = AgentSkillInstaller(home: home, skill: "skill v1")

    #expect(installer.state(for: .claudeCode) == .notInstalled)
    try installer.install(for: .claudeCode)
    try installer.install(for: .codex)

    #expect(try String(contentsOf: home.appendingPathComponent(".claude/skills/lens/SKILL.md"), encoding: .utf8)
      == "skill v1")
    #expect(try String(contentsOf: home.appendingPathComponent(".codex/skills/lens/SKILL.md"), encoding: .utf8)
      == "skill v1")
    #expect(installer.state(for: .claudeCode) == .installed)
    #expect(installer.state(for: .codex) == .installed)
  }

  @Test
  func `a skill file that differs from this Lens reads as outdated until it is replaced`() throws {
    let home = try temporaryHome()
    try AgentSkillInstaller(home: home, skill: "skill v1").install(for: .claudeCode)
    let newer = AgentSkillInstaller(home: home, skill: "skill v2")

    #expect(newer.state(for: .claudeCode) == .outdated)
    try newer.install(for: .claudeCode)
    #expect(newer.state(for: .claudeCode) == .installed)
  }

  @Test
  func `installing touches only the lens skill folder`() throws {
    let home = try temporaryHome()
    let claude = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: claude.appendingPathComponent("settings.json"))

    try AgentSkillInstaller(home: home, skill: "skill").install(for: .claudeCode)

    let entries = try FileManager.default.subpathsOfDirectory(atPath: claude.path).sorted()
    #expect(entries == ["settings.json", "skills", "skills/lens", "skills/lens/SKILL.md"])
    #expect(try Data(contentsOf: claude.appendingPathComponent("settings.json")) == Data("{}".utf8))
  }

  @Test
  func `the bundled skill names itself lens`() throws {
    let skill = try #require(AgentSkillInstaller.bundledSkill)
    #expect(skill.hasPrefix("---\nname: lens\n"))
  }

  @Test
  func `every tool in the skill's table is a Lens tool`() throws {
    let skill = try #require(AgentSkillInstaller.bundledSkill)
    let catalog = Set((LensToolCatalog.tools + LensToolCatalog.controlTools).map(\.name))
    let tableTools = skill.split(separator: "\n").compactMap { line -> String? in
      guard line.hasPrefix("| `") else { return nil }
      return line.dropFirst(3).split(separator: "`").first.map(String.init)
    }

    #expect(tableTools.count >= 10)
    #expect(tableTools.filter { !catalog.contains($0) } == [])
  }
}
