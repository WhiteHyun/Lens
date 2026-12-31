import Foundation
import Testing
@testable import CaptureSettingsFeature

struct LoadHelperCommandTests {
  @Test
  func `the command runs the script from the checkout the source file is in`() throws {
    let checkout = try temporaryFolder(named: "Lens")
    defer { try? FileManager.default.removeItem(at: checkout.deletingLastPathComponent()) }
    try Data().write(to: checkout.appendingPathComponent("load_helper.sh"))
    let source = checkout.appendingPathComponent("Modules/Features/CaptureSettingsFeature/Sources/View.swift")

    #expect(LoadHelperCommand.text(sourceFile: source.path) == "cd '\(checkout.path)' && ./load_helper.sh")
  }

  @Test
  func `a build made in a nested worktree names the worktree, not the checkout around it`() throws {
    let checkout = try temporaryFolder(named: "Lens")
    defer { try? FileManager.default.removeItem(at: checkout.deletingLastPathComponent()) }
    let worktree = checkout.appendingPathComponent(".claude/worktrees/feature")
    try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    try Data().write(to: checkout.appendingPathComponent("load_helper.sh"))
    try Data().write(to: worktree.appendingPathComponent("load_helper.sh"))
    let source = worktree.appendingPathComponent("Modules/Features/CaptureSettingsFeature/Sources/View.swift")

    #expect(LoadHelperCommand.text(sourceFile: source.path) == "cd '\(worktree.path)' && ./load_helper.sh")
  }

  @Test
  func `a path with a space or a quote stays one word in the shell`() throws {
    let checkout = try temporaryFolder(named: "My Lens's copy")
    defer { try? FileManager.default.removeItem(at: checkout.deletingLastPathComponent()) }
    try Data().write(to: checkout.appendingPathComponent("load_helper.sh"))
    let source = checkout.appendingPathComponent("Sources/View.swift")
    let parent = checkout.deletingLastPathComponent().path

    #expect(
      LoadHelperCommand.text(sourceFile: source.path) == "cd '\(parent)/My Lens'\\''s copy' && ./load_helper.sh"
    )
  }

  @Test
  func `without the sources on this Mac the command is the bare script`() throws {
    let folder = try temporaryFolder(named: "NoScript")
    defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
    let source = folder.appendingPathComponent("Sources/View.swift")

    #expect(LoadHelperCommand.text(sourceFile: source.path) == "./load_helper.sh")
  }

  @Test
  func `this build's command names the repository, where the script is`() throws {
    let command = LoadHelperCommand.text()
    let prefix = "cd '"
    let suffix = "' && ./load_helper.sh"
    try #require(command.hasPrefix(prefix) && command.hasSuffix(suffix))
    let folder = String(command.dropFirst(prefix.count).dropLast(suffix.count))

    #expect(FileManager.default.fileExists(atPath: folder + "/load_helper.sh"))
    #expect(FileManager.default.fileExists(atPath: folder + "/Project.swift"))
  }

  private func temporaryFolder(named name: String) throws -> URL {
    let parent = FileManager.default.temporaryDirectory
      .appendingPathComponent("LoadHelperCommandTests-\(UUID().uuidString)")
    let folder = parent.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.resolvingSymlinksInPath()
  }
}
