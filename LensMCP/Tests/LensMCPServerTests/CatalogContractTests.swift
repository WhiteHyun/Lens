import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct CatalogContractTests {
  @Test
  func `the catalog lists exactly the read tools, all read-only`() {
    #expect(LensToolCatalog.tools.map(\.name) == [
      "get_status",
      "list_transactions",
      "wait_for_transactions",
      "summarize_traffic",
      "list_rules",
      "export_rules",
      "list_paused",
      "get_transaction",
      "get_websocket_messages",
      "export_curl",
      "export_session_har",
      "list_sessions",
      "list_requests",
      "get_request",
    ])
    let allReadOnly = LensToolCatalog.tools.allSatisfy(\.isReadOnly)
    #expect(allReadOnly)
  }

  @Test
  func `every catalog tool is implemented by the toolbox`() async {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: []))
    for tool in LensToolCatalog.tools {
      let arguments: JSONValue = tool.name == "wait_for_transactions" ? ["timeout_seconds": 0] : [:]
      let result = await toolbox.call(tool.name, arguments: arguments)
      #expect(!(result.texts.first ?? "").hasPrefix("Unknown tool"), "\(tool.name)")
    }
  }

  @Test
  func `control tools are listed separately and none is read-only`() {
    #expect(LensToolCatalog.controlTools.map(\.name) == [
      "create_rule",
      "create_map_local_from_transaction",
      "set_rule_enabled",
      "set_rule_devices",
      "delete_rule",
      "set_breakpoints_armed",
      "resolve_breakpoint",
      "replay_transaction",
      "start_proxy",
      "stop_proxy",
      "set_system_proxy",
      "set_capture_paused",
      "inspect_host",
      "start_recording",
      "stop_recording",
      "save_snapshot",
      "save_request",
      "save_collection",
      "move_collection_item",
      "delete_request",
      "delete_collection",
      "send_request",
      "save_environment",
      "delete_environment",
      "create_folder",
      "update_folder",
      "move_item",
      "delete_folder",
      "import_rules",
    ])
    let anyReadOnly = LensToolCatalog.controlTools.contains(where: \.isReadOnly)
    #expect(!anyReadOnly)
    #expect(LensToolCatalog.controlTools.first { $0.name == "delete_rule" }?.isDestructive == true)
    let openWorld = (LensToolCatalog.tools + LensToolCatalog.controlTools).filter(\.isOpenWorld).map(\.name)
    #expect(openWorld == ["replay_transaction", "send_request"])
    let all = LensToolCatalog.tools + LensToolCatalog.controlTools
    #expect(LensToolCatalog.listed(ToolAccess(control: true, fullTools: true)) == all)
    #expect(LensToolCatalog.listed(ToolAccess(control: false, fullTools: true)) == LensToolCatalog.tools)
  }

  @Test
  func `the core set leaves out full tools and stays small`() {
    let names = Set(LensToolCatalog.tools.map(\.name) + LensToolCatalog.controlTools.map(\.name))
    #expect(LensToolCatalog.fullToolNames.isSubset(of: names))

    let core = LensToolCatalog.listed(ToolAccess(control: true, fullTools: false)).map(\.name)
    #expect(core == [
      "get_status",
      "list_transactions",
      "wait_for_transactions",
      "summarize_traffic",
      "list_rules",
      "list_paused",
      "get_transaction",
      "create_map_local_from_transaction",
      "set_rule_enabled",
      "set_rule_devices",
      "set_breakpoints_armed",
      "resolve_breakpoint",
      "replay_transaction",
      "inspect_host",
    ])
    #expect(LensToolCatalog.listed(.coreReadOnly).map(\.name) == Array(core.prefix(7)))
  }

  @Test
  func `tools that read traffic can read a saved session`() {
    for name in LensToolCatalog.sessionReadTools {
      let tool = LensToolCatalog.tools.first { $0.name == name }
      #expect(tool?.inputSchema["properties"]?["session_id"] != nil, "\(name)")
    }
  }

  @Test
  func `every control tool is implemented by the toolbox`() async {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: []), control: FakeControl())
    for tool in LensToolCatalog.controlTools {
      let result = await toolbox.call(tool.name, arguments: [:])
      #expect(!(result.texts.first ?? "").hasPrefix("Unknown tool"), "\(tool.name)")
    }
  }

  @Test
  func `id is required wherever a transaction is addressed`() {
    for name in ["get_transaction", "get_websocket_messages", "export_curl"] {
      let tool = LensToolCatalog.tools.first { $0.name == name }
      #expect(tool?.inputSchema["required"] == ["id"], "\(name)")
    }
  }
}
