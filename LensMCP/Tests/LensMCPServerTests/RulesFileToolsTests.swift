import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct RulesFileToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")
  private let file: LensRulesFile = .init(items: [
    .folder(.init(name: "Checkout", isEnabled: true, items: [
      .rule(.mapLocal(MapLocalRule(name: "Orders from disk", matchPattern: "*/orders", localPath: "/tmp/orders.json")))
    ])),
    .rule(.breakpoint(BreakpointRule(name: "Pause login", matchPattern: "*/login"))),
  ])

  private func call(_ control: FakeControl, _ tool: String, _ arguments: JSONValue = [:]) async -> ToolResult {
    await MCPToolbox(snapshots: FixedSnapshots(transactions: []), control: control)
      .call(tool, arguments: arguments, client: client)
  }

  @Test
  func `export_rules returns a summary and then the file`() async throws {
    let control = FakeControl()
    await control.setExportFile(file)
    let folder = UUID()

    let result = await call(control, "export_rules", ["folder_id": .string(folder.uuidString)])

    #expect(!result.isError, "\(result.texts)")
    #expect(result.texts.count == 2)
    let summary = try JSONValue.decode(result.texts[0])
    #expect(summary["rule_count"] == 2)
    #expect(summary["folder_count"] == 1)
    #expect(try LensRulesFile.decode(Data(result.texts[1].utf8)) == file)
    #expect(await control.exportedFolderIDs == [folder])
  }

  @Test
  func `import_rules hands the parsed file to Lens and says the folder is off`() async throws {
    let control = FakeControl()
    let text = try #require(String(data: file.encoded(), encoding: .utf8))

    let result = await call(control, "import_rules", ["file": .string(text), "name": "team.lensrules"])

    #expect(!result.isError, "\(result.texts)")
    let output = try JSONValue.decode(result.texts[0])
    #expect(output["folder"]?["enabled"] == false)
    #expect(output["rule_count"] == 2)
    #expect(output["local_file_rules"] == ["Orders from disk"])
    #expect(await control.imports.map(\.file) == [file])
    #expect(await control.imports.map(\.name) == ["team.lensrules"])
    #expect(await control.clients == [client])
  }

  @Test
  func `import_rules refuses what isn't a rules file before reaching Lens`() async {
    let control = FakeControl()

    let result = await call(control, "import_rules", ["file": "not json", "name": "x"])

    #expect(result.isError)
    #expect(result.texts[0].contains(".lensrules"))
    #expect(await control.imports.isEmpty)
  }

  @Test
  func `import_rules needs Control`() async throws {
    let control = FakeControl(enabled: false)
    let text = try #require(String(data: file.encoded(), encoding: .utf8))

    let result = await call(control, "import_rules", ["file": .string(text), "name": "x"])

    #expect(result.isError)
    #expect(await control.imports.isEmpty)
  }
}
