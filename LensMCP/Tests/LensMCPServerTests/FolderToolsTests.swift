import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct FolderToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")
  private let agentFolder: UUID = .init()
  private let checkout: UUID = .init()
  private let mock: RewriteRule = .init(name: "Trace header")
  private let parked: RewriteRule = .init(name: "Parked")

  private func control() -> FakeControl {
    FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      rewrite: [mock, parked],
      agentRuleIDs: [mock.id],
      folders: [
        RuleFolderInfo(id: agentFolder, name: "Agent changes", parentID: nil, isEnabled: true, isAgentFolder: true),
        RuleFolderInfo(id: checkout, name: "Checkout", parentID: nil, isEnabled: false),
      ],
      ruleFolderIDs: [mock.id: agentFolder, parked.id: checkout],
    ))
  }

  private func call(_ control: FakeControl, _ tool: String, _ arguments: JSONValue = [:]) async -> ToolResult {
    await MCPToolbox(snapshots: FixedSnapshots(transactions: []), control: control)
      .call(tool, arguments: arguments, client: client)
  }

  @Test
  func `list_rules shows the folders and where each rule sits`() async throws {
    let output = try await call(control(), "list_rules").json()

    let folders = try #require(output["folders"]?.arrayValue)
    #expect(folders.map { $0["name"] } == ["Agent changes", "Checkout"])
    #expect(folders.map { $0["agent_changes"] } == [true, false])
    #expect(folders[1]["enabled"] == false)
    let rules = try #require(output["rules"]?.arrayValue)
    #expect(rules.map { $0["folder_id"] } == [.string(agentFolder.uuidString), .string(checkout.uuidString)])
  }

  @Test
  func `set_rule_enabled switches a folder when given a folder id`() async throws {
    let control = control()

    let output = try await call(control, "set_rule_enabled", ["id": .string(checkout.uuidString), "enabled": true]).json()

    #expect(await control.folderUpdates.map(\.enabled) == [true])
    #expect(output["folder"]?["enabled"] == true)
  }

  @Test
  func `folders can be created, renamed and moved with the full tool set`() async throws {
    let control = control()

    let created = try await call(control, "create_folder", ["name": "Retries", "parent_id": .string(checkout.uuidString)])
      .json()
    _ = try await call(control, "update_folder", ["id": .string(checkout.uuidString), "name": "Payments"]).json()
    _ = try await call(control, "move_item", ["id": .string(parked.id.uuidString), "index": 0]).json()

    #expect(created["folder"]?["name"] == "Retries")
    #expect(await control.createdFolders.map(\.parentID) == [checkout])
    #expect(await control.folderUpdates.map(\.name) == ["Payments"])
    let move = try #require(await control.moves.first)
    #expect(move.item == .rule(parked.id))
    #expect(move.folderID == nil)
    #expect(move.index == 0)
  }

  @Test
  func `a folder with rules is deleted only with delete_contents`() async throws {
    let control = control()

    let refused = await call(control, "delete_folder", ["id": .string(checkout.uuidString)])
    let deleted = try await call(control, "delete_folder", ["id": .string(checkout.uuidString), "delete_contents": true])
      .json()

    #expect(refused.isError)
    #expect(refused.texts[0].contains("delete_contents"))
    #expect(await control.deletedFolders == [checkout])
    #expect(deleted["deleted"]?["rules"] == 1)
  }

  @Test
  func `folder structure tools need the full tool set`() async {
    let control = control()
    await control.setFullToolSet(false)

    let result = await call(control, "create_folder", ["name": "Retries"])

    #expect(result.isError)
    #expect(await control.createdFolders.isEmpty)
  }
}
