import Foundation
import LensMCPProtocol

extension MCPToolbox {
  func runFolderTool(
    _ tool: ControlTool,
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    switch tool {
    case .createFolder:
      guard let name = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
        throw ToolFailure(message: "`name` is required.")
      }
      let parentID = try arguments.uuid(optional: "parent_id", describing: "a folder id from list_rules")
      let devices = try await ruleDevices(arguments)
      try await requireControlEnabled(control)
      let folder = try await Self.perform { () async throws(ControlFailure) in
        try await control.createFolder(name: name, parentID: parentID, devices: devices, client: client)
      }
      return await .object(render(folder, with: control))

    case .updateFolder:
      let id = try arguments.uuid("id", describing: "a folder id from list_rules")
      let name = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
      let enabled = try arguments.optionalBool("enabled")
      guard name?.isEmpty == false || enabled != nil else {
        throw ToolFailure(message: "Pass `name`, `enabled` or both.")
      }
      try await requireControlEnabled(control)
      let folder = try await Self.perform { () async throws(ControlFailure) in
        try await control.updateFolder(id: id, name: name, enabled: enabled, client: client)
      }
      return await .object(render(folder, with: control))

    case .moveItem:
      let id = try arguments.uuid("id", describing: "a rule or folder id from list_rules")
      let folderID = try arguments.uuid(optional: "folder_id", describing: "a folder id from list_rules")
      let index = try arguments.optionalInt("index", in: 0 ... Int.max)
      try await requireControlEnabled(control)
      let inventory = await control.ruleInventory()
      let item: RuleTreeRef = inventory.folders.contains { $0.id == id } ? .folder(id) : .rule(id)
      try await Self.perform { () async throws(ControlFailure) in
        try await control.moveItem(item, toFolder: folderID, index: index, client: client)
      }
      return [
        "moved": .string(id.uuidString),
        "folder_id": folderID.map { .string($0.uuidString) } ?? .null,
        "note": .string("The Rules tree's order is the apply order. Call list_rules to see it."),
      ]

    case .deleteFolder:
      let id = try arguments.uuid("id", describing: "a folder id from list_rules")
      let deletesContents = try arguments.optionalBool("delete_contents") ?? false
      try await requireControlEnabled(control)
      let inventory = await control.ruleInventory()
      let isEmpty = !inventory.ruleFolderIDs.values.contains(id) && !inventory.folders.contains { $0.parentID == id }
      guard isEmpty || deletesContents else {
        throw ToolFailure(message: """
          That folder holds rules or folders, which would be deleted with it. Pass delete_contents: true to delete \
          them too, or move what you want to keep out first (move_item).
          """)
      }
      let deleted = try await Self.perform { () async throws(ControlFailure) in
        try await control.deleteFolder(id: id, client: client)
      }
      return [
        "deleted": [
          "id": .string(deleted.folder.id.uuidString),
          "name": .string(deleted.folder.name),
          "rules": .integer(deleted.ruleCount),
        ]
      ]

    default:
      return .null
    }
  }

  func requireControlEnabled(_ control: any LensControlProvider) async throws(ToolFailure) {
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
  }
}
