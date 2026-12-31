import Foundation
import LensMCPProtocol

extension MCPToolbox {
  func exportRules(_ arguments: ToolArguments) async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let folderID = try arguments.uuid(optional: "folder_id", describing: "a folder id from list_rules")
    let file = try await Self.perform { () async throws(ControlFailure) in try await control.exportRules(folderID: folderID) }
    guard let data = try? file.encoded(), let text = String(data: data, encoding: .utf8) else {
      throw ToolFailure(message: "Lens couldn't write the rules as a file.")
    }
    let summary: JSONValue = await [
      "space": .string(control.ruleInventory().spaceName),
      "rule_count": .integer(file.ruleCount),
      "folder_count": .integer(file.folderCount),
      "file_extension": .string(LensRulesFile.fileExtension),
    ]
    return ToolResult(texts: [summary.encoded(), text])
  }

  func importRules(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    guard let text = try arguments.string("file") else { throw ToolFailure(message: "`file` is required.") }
    guard let name = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
      throw ToolFailure(message: "`name` is required.")
    }
    let file: LensRulesFile
    do {
      file = try LensRulesFile.decode(Data(text.utf8))
    } catch {
      throw ToolFailure(message: error.description)
    }
    guard file.ruleCount > 0 else { throw ToolFailure(message: "The file holds no rules.") }
    try await requireControlEnabled(control)
    let imported = try await Self.perform { () async throws(ControlFailure) in
      try await control.importRules(file, name: name, client: client)
    }
    var output: [String: JSONValue] = [
      "folder": RuleRendering.json(imported.folder),
      "rule_count": .integer(imported.ruleCount),
      "note": "The folder is off. Check the rules with list_rules, then turn it on with set_rule_enabled.",
    ]
    if !imported.localFileRules.isEmpty {
      output["local_file_rules"] = .array(imported.localFileRules.map(JSONValue.string))
    }
    return .object(output)
  }
}
