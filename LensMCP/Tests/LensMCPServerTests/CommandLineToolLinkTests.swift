import Foundation
import LensMCPServer
import Testing

struct CommandLineToolLinkTests {
  private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lens-cli-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  @Test
  func `the link's state follows what is at its path`() throws {
    let folder = try temporaryFolder()
    let target = folder.appendingPathComponent("Lens.app/Contents/MacOS/lens-mcp").path
    let linkPath = folder.appendingPathComponent("bin/lens").path
    let link = CommandLineToolLink(linkPath: linkPath, target: target)
    #expect(link.state() == .notInstalled)

    try FileManager.default.createDirectory(atPath: folder.appendingPathComponent("bin").path, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
    #expect(link.state() == .installed)

    try FileManager.default.removeItem(atPath: linkPath)
    try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: "/opt/other/lens")
    #expect(link.state() == .other("/opt/other/lens"))

    try FileManager.default.removeItem(atPath: linkPath)
    try Data("#!/bin/sh".utf8).write(to: URL(filePath: linkPath))
    #expect(link.state() == .other(linkPath))
  }

  @Test
  func `the install script links with the admin password and quotes both paths`() {
    let link = CommandLineToolLink(
      linkPath: "/usr/local/bin/lens",
      target: "/Applications/Lens \"Beta\".app/Contents/MacOS/lens-mcp",
    )

    #expect(link.installScript == #"""
      do shell script "mkdir -p '/usr/local/bin' && ln -sfn '/Applications/Lens \"Beta\".app/Contents/MacOS/lens-mcp' '/usr/local/bin/lens'" with administrator privileges
      """#)
  }

  @Test
  func `single quotes in a path survive the shell`() {
    let link = CommandLineToolLink(linkPath: "/usr/local/bin/lens", target: "/Users/o'neil/Lens.app/Contents/MacOS/lens-mcp")

    #expect(link.installScript.contains(#"'/Users/o'\\''neil/Lens.app/Contents/MacOS/lens-mcp'"#))
  }
}
