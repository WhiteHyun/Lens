import Foundation
import LensMCPProtocol
import ProxyEngine

enum ControlTool: String, CaseIterable {
  case createRule = "create_rule"
  case createMapLocalFromTransaction = "create_map_local_from_transaction"
  case setRuleEnabled = "set_rule_enabled"
  case setRuleDevices = "set_rule_devices"
  case deleteRule = "delete_rule"
  case setBreakpointsArmed = "set_breakpoints_armed"
  case resolveBreakpoint = "resolve_breakpoint"
  case replayTransaction = "replay_transaction"
  case startProxy = "start_proxy"
  case stopProxy = "stop_proxy"
  case setSystemProxy = "set_system_proxy"
  case setCapturePaused = "set_capture_paused"
  case inspectHost = "inspect_host"
  case startRecording = "start_recording"
  case stopRecording = "stop_recording"
  case saveSnapshot = "save_snapshot"
  case saveRequest = "save_request"
  case saveCollection = "save_collection"
  case moveCollectionItem = "move_collection_item"
  case deleteRequest = "delete_request"
  case deleteCollection = "delete_collection"
  case sendRequest = "send_request"
  case saveEnvironment = "save_environment"
  case deleteEnvironment = "delete_environment"
  case createFolder = "create_folder"
  case updateFolder = "update_folder"
  case moveItem = "move_item"
  case deleteFolder = "delete_folder"
  case importRules = "import_rules"
}

extension MCPToolbox {
  static let controlOffMessage = """
    Changing Lens is turned off. Ask the user to set "AI clients" to "Read and change" in Lens › Settings › MCP, \
    then call the tool again.
    """

  static let startProxyNote = """
    Only the Lens listener started; the Mac's system proxy is unchanged. Clients that already point at this endpoint \
    (simulators, devices, curl -x, apps configured for it) are captured now. For this Mac's other apps and browsers, \
    call set_system_proxy, which asks the user first.
    """

  static let systemProxyOnNote = """
    This Mac's apps and browsers go through Lens now, except connections they already had open and apps that ignore \
    the system proxy. Lens captures only its inspected hosts (inspect_host adds one). It was off before: turn it off \
    again when you are done.
    """

  static let noControlMessage = "This Lens connection can't change rules. Make sure the Lens app is running."

  func listRules() async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let inventory = await shownInventory(control)
    let rules = inventory.mapLocal.map(AnyRule.mapLocal)
      + inventory.rewrite.map(AnyRule.rewrite)
      + inventory.breakpoints.map(AnyRule.breakpoint)
    let output: JSONValue = [
      "space": .string(inventory.spaceName),
      "can_edit": .bool(inventory.canEdit),
      "breakpoints_armed": .bool(inventory.breakpointsArmed),
      "evaluation": .string(RuleRendering.evaluationNote),
      "folders": .array(inventory.folders.map { RuleRendering.json($0, devices: inventory.devices(of: $0.id)) }),
      "rules": .array(rules.map { Self.render($0, in: inventory) }),
    ]
    return ToolResult(texts: [output.encoded()])
  }

  func runControl(
    _ tool: ControlTool,
    _ arguments: ToolArguments,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let output: JSONValue
    switch tool {
    case .createRule:
      let rule = try Self.rule(from: arguments)
      let devices = try await ruleDevices(arguments)
      try await Self.requireControl(control)
      let created = try await Self.perform { () async throws(ControlFailure) in
        try await control.createRule(rule, devices: devices, client: client)
      }
      var fields = await render(created, with: control)
      if let host = created.namedHost, await !InspectedHosts.matches(host, patterns: control.inspectedHosts()) {
        fields["warning"] = .string(Self.uninspectedHostWarning(host))
      }
      output = .object(fields)

    case .createMapLocalFromTransaction:
      let id = try arguments.uuid("id", describing: "a transaction id from list_transactions")
      let overrides = try await MapLocalOverrides(
        name: arguments.string("name"),
        statusCode: arguments.optionalInt("status", in: 100 ... 599),
        body: arguments.string("body"),
        contentType: arguments.string("content_type"),
        headers: arguments.headers("headers")?.map { OrderedHeader(name: $0, value: $1) },
        matchLimit: arguments.optionalInt("match_limit", in: MapLocalRule.matchLimitRange),
        devices: ruleDevices(arguments),
      )
      try await Self.requireControl(control)
      let rule = try await Self.perform { () async throws(ControlFailure) in
        try await control.createMapLocalRule(fromTransaction: id, overrides: overrides, client: client)
      }
      output = await .object(render(.mapLocal(rule), with: control))

    case .setRuleEnabled:
      let id = try arguments.uuid("id", describing: "a rule or folder id from list_rules")
      guard let enabled = try arguments.optionalBool("enabled") else {
        throw ToolFailure(message: "`enabled` is required: true or false.")
      }
      try await Self.requireControl(control)
      if await control.ruleInventory().folders.contains(where: { $0.id == id }) {
        let folder = try await Self.perform { () async throws(ControlFailure) in
          try await control.updateFolder(id: id, name: nil, enabled: enabled, client: client)
        }
        output = await .object(render(folder, with: control))
        break
      }
      let rule = try await Self.perform { () async throws(ControlFailure) in
        try await control.setRuleEnabled(id: id, enabled: enabled, client: client)
      }
      output = await .object(render(rule, with: control))

    case .setRuleDevices:
      output = try await setRuleDevices(arguments, control: control, client: client)

    case .deleteRule:
      let id = try arguments.uuid("id", describing: "a rule id from list_rules")
      try await Self.requireControl(control)
      let rule = try await Self
        .perform { () async throws(ControlFailure) in try await control.deleteRule(id: id, client: client) }
      output = ["deleted": RuleRendering.json(rule, viaMCP: false)]

    case .setBreakpointsArmed:
      guard let armed = try arguments.optionalBool("armed") else {
        throw ToolFailure(message: "`armed` is required: true or false.")
      }
      try await Self.requireControl(control)
      try await Self.perform { () async throws(ControlFailure) in try await control.setBreakpointsArmed(armed, client: client) }
      output = ["breakpoints_armed": .bool(armed)]

    case .resolveBreakpoint:
      output = try await resolveBreakpoint(arguments, control: control, client: client)

    case .replayTransaction:
      output = try await replayTransaction(arguments, control: control, client: client)

    case .startProxy:
      try await Self.requireControl(control)
      let endpoint = try await Self.perform { () async throws(ControlFailure) in try await control.startProxy(client: client) }
      output = [
        "running": true,
        "endpoint": .string(endpoint),
        "note": .string(Self.startProxyNote),
      ]

    case .stopProxy:
      try await Self.requireControl(control)
      try await Self.perform { () async throws(ControlFailure) in try await control.stopProxy(client: client) }
      output = ["running": false]

    case .setSystemProxy:
      guard let enabled = try arguments.optionalBool("enabled") else {
        throw ToolFailure(message: "`enabled` is required: true or false.")
      }
      try await Self.requireControl(control)
      let changed = try await Self.perform { () async throws(ControlFailure) in
        try await control.setSystemProxy(enabled, client: client)
      }
      output = enabled && changed
        ? ["system_proxy": true, "changed": true, "note": .string(Self.systemProxyOnNote)]
        : ["system_proxy": .bool(enabled), "changed": .bool(changed)]

    case .setCapturePaused:
      guard let paused = try arguments.optionalBool("paused") else {
        throw ToolFailure(message: "`paused` is required: true or false.")
      }
      try await Self.requireControl(control)
      try await Self.perform { () async throws(ControlFailure) in try await control.setCapturePaused(paused, client: client) }
      output = ["capture_paused": .bool(paused)]

    case .inspectHost:
      guard
        let host = try arguments.string("host")?.trimmingCharacters(in: .whitespaces).lowercased(),
        InspectedHosts.isHostPattern(host)
      else {
        throw ToolFailure(message: """
          `host` is required: a host name without scheme, port or path, like api.example.com, or *.example.com for a \
          domain and all its subdomains.
          """)
      }
      try await Self.requireControl(control)
      let hosts = try await Self.perform { () async throws(ControlFailure) in
        try await control.inspectHost(host, client: client)
      }
      output = [
        "inspected_hosts": .array(InspectedHosts.normalized(hosts).map(JSONValue.string)),
        "note": "Applies to new connections. A connection the client already has open stays as it was.",
      ]

    case .startRecording:
      let metadata = try Self.sessionMetadata(arguments)
      try await Self.requireControl(control)
      let session = try await Self.perform { () async throws(ControlFailure) in
        try await control.startRecording(metadata, client: client)
      }
      output = ["recording": Self.json(session)]

    case .stopRecording:
      try await Self.requireControl(control)
      let session = try await Self.perform { () async throws(ControlFailure) in try await control.stopRecording(client: client) }
      output = ["session": Self.json(session)]

    case .saveSnapshot:
      let metadata = try Self.sessionMetadata(arguments)
      try await Self.requireControl(control)
      let selection = try await snapshotSelection(arguments)
      let session = try await Self.perform { () async throws(ControlFailure) in
        try await control.saveSnapshot(metadata, transactionIDs: selection.ids, client: client)
      }
      var fields: [String: JSONValue] = ["session": Self.json(session)]
      fields["unchecked"] = Self.unchecked(selection.unchecked)
      output = .object(fields)

    case .saveRequest:
      output = try await saveRequest(arguments, control: control, client: client)

    case .saveCollection:
      output = try await saveCollection(arguments, control: control, client: client)

    case .moveCollectionItem:
      output = try await moveCollectionItem(arguments, control: control, client: client)

    case .deleteRequest:
      output = try await deleteRequest(arguments, control: control, client: client)

    case .deleteCollection:
      output = try await deleteCollection(arguments, control: control, client: client)

    case .sendRequest:
      output = try await sendRequest(arguments, control: control, client: client)

    case .saveEnvironment:
      output = try await saveEnvironment(arguments, control: control, client: client)

    case .deleteEnvironment:
      output = try await deleteEnvironment(arguments, control: control, client: client)

    case .createFolder, .updateFolder, .moveItem, .deleteFolder:
      output = try await runFolderTool(tool, arguments, control: control, client: client)

    case .importRules:
      output = try await importRules(arguments, control: control, client: client)
    }
    return ToolResult(texts: [output.encoded()])
  }

  private func shownInventory(_ control: any LensControlProvider) async -> ShownRuleInventory {
    let inventory = await control.ruleInventory()
    guard !inventory.deviceLimits.isEmpty else { return ShownRuleInventory(inventory: inventory) }
    return await ShownRuleInventory(inventory: inventory, choices: deviceChoices(in: snapshots.snapshot()))
  }

  private func render(_ rule: AnyRule, with control: any LensControlProvider) async -> [String: JSONValue] {
    let inventory = await shownInventory(control)
    var fields = ["rule": Self.render(rule, in: inventory)]
    fields["note"] = inventory.folderNote(for: rule.id)
    return fields
  }

  func render(_ folder: RuleFolderInfo, with control: any LensControlProvider) async -> [String: JSONValue] {
    let inventory = await shownInventory(control)
    var fields = ["folder": RuleRendering.json(folder, devices: inventory.devices(of: folder.id))]
    fields["note"] = inventory.folderNote(for: folder.id)
    return fields
  }

  private func setRuleDevices(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a rule or folder id from list_rules")
    guard try arguments.strings("devices") != nil else {
      throw ToolFailure(message: "`devices` is required: the devices to apply it to, or [] for every device.")
    }
    let devices = try await ruleDevices(arguments)
    try await Self.requireControl(control)
    let isFolder = await control.ruleInventory().folders.contains { $0.id == id }
    try await Self.perform { () async throws(ControlFailure) in
      try await control.setRuleDevices(devices, for: isFolder ? .folder(id) : .rule(id), client: client)
    }
    let inventory = await control.ruleInventory()
    if let folder = inventory.folders.first(where: { $0.id == id }) {
      return await .object(render(folder, with: control))
    }
    guard let rule = inventory.rule(id: id) else {
      throw ToolFailure(message: "The rule isn't there anymore. Call list_rules for current ids.")
    }
    return await .object(render(rule, with: control))
  }

  private static func render(_ rule: AnyRule, in inventory: ShownRuleInventory) -> JSONValue {
    var matchesLeft: Int?
    if case let .mapLocal(mapLocal) = rule {
      matchesLeft = inventory.matchesLeft(for: mapLocal)
    }
    return RuleRendering.json(
      rule,
      viaMCP: inventory.agentRuleIDs.contains(rule.id),
      folderIsOff: inventory.inactiveRuleIDs.contains(rule.id),
      folderID: inventory.ruleFolderIDs[rule.id],
      matchesLeft: matchesLeft,
      devices: inventory.devices(of: rule.id),
    )
  }

  private static func requireControl(_ control: any LensControlProvider) async throws(ToolFailure) {
    guard await control.isControlEnabled() else {
      throw ToolFailure(message: controlOffMessage)
    }
  }

  @discardableResult
  static func perform<T>(_ change: () async throws(ControlFailure) -> T) async throws(ToolFailure) -> T {
    do {
      return try await change()
    } catch {
      throw ToolFailure(message: error.message)
    }
  }

  static func uninspectedHostWarning(_ host: String) -> String {
    "Lens doesn't inspect \(host), so this rule won't apply to its traffic yet. Call inspect_host with \(host) first."
  }

  private static func rule(from arguments: ToolArguments) throws(ToolFailure) -> AnyRule {
    let kinds = ["breakpoint", "map_local", "rewrite"]
    guard let kind = try arguments.string("kind"), kinds.contains(kind) else {
      throw ToolFailure(message: "`kind` must be one of: \(kinds.joined(separator: ", ")).")
    }
    guard let name = try arguments.string("name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
      throw ToolFailure(message: "`name` is required: a short label people will see in Lens's Rules list.")
    }
    let pattern = try arguments.string("match_pattern").flatMap { $0.isEmpty ? nil : $0 }
    let mode = try matchMode(arguments, pattern: pattern)
    let method = try arguments.string("method")
      .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
      .flatMap { $0.isEmpty || $0 == "ANY" ? nil : $0 }
    let enabled = try arguments.bool("enabled", default: true)
    let matchLimit = try arguments.optionalInt("match_limit", in: MapLocalRule.matchLimitRange)
    guard matchLimit == nil || kind == "map_local" else {
      throw ToolFailure(message: "`match_limit` applies only to map_local rules.")
    }

    switch kind {
    case "breakpoint":
      let request = try arguments.bool("pause_request", default: true)
      let response = try arguments.bool("pause_response", default: false)
      guard request || response else {
        throw ToolFailure(message: "`pause_request` and `pause_response` can't both be false.")
      }
      return .breakpoint(BreakpointRule(
        isEnabled: enabled,
        name: name,
        matchPattern: pattern,
        matchMethod: method,
        matchMode: mode,
        interceptRequest: request,
        interceptResponse: response,
      ))

    case "map_local":
      return try .mapLocal(MapLocalRule(
        isEnabled: enabled,
        name: name,
        matchPattern: pattern,
        matchMethod: method,
        matchMode: mode,
        responseSource: .inlineBody,
        responseBody: arguments.string("body") ?? "",
        responseContentType: arguments.string("content_type"),
        statusCode: arguments.int("status", in: 100 ... 599, default: 200),
        responseHeaders: arguments.headers("headers") ?? [],
        matchLimit: matchLimit,
      ))

    default:
      guard let entries = try arguments.array("actions"), !entries.isEmpty else {
        throw ToolFailure(message: "`actions` needs at least one action for a rewrite rule.")
      }
      var actions = [RewriteAction]()
      for entry in entries {
        try actions.append(action(from: ToolArguments(entry)))
      }
      return .rewrite(RewriteRule(
        isEnabled: enabled,
        name: name,
        matchPattern: pattern,
        matchMethod: method,
        matchMode: mode,
        actions: actions,
      ))
    }
  }

  private static func matchMode(_ arguments: ToolArguments, pattern: String?) throws(ToolFailure) -> MatchMode {
    let raw = try arguments.string("match_mode") ?? MatchMode.glob.rawValue
    guard let mode = MatchMode(rawValue: raw) else {
      throw ToolFailure(message: "`match_mode` must be glob or regex.")
    }
    if mode == .regex, let pattern {
      do {
        _ = try NSRegularExpression(pattern: pattern)
      } catch {
        throw ToolFailure(message: "`match_pattern` is not a valid regular expression: \(pattern)")
      }
    }
    return mode
  }

  private static func action(from arguments: ToolArguments) throws(ToolFailure) -> RewriteAction {
    let names = RuleRendering.actionTypeNames
    guard let typeName = try arguments.string("type"), let type = names.first(where: { $0.0 == typeName })?.1 else {
      throw ToolFailure(message: "Each action's `type` must be one of: \(names.map(\.0).joined(separator: ", ")).")
    }
    let phaseName = try arguments.string("phase") ?? RewritePhase.request.rawValue
    guard let phase = RewritePhase(rawValue: phaseName) else {
      throw ToolFailure(message: "An action's `phase` must be request or response.")
    }
    let headerName = try arguments.string("header_name") ?? ""
    let find = try arguments.string("find") ?? ""
    let status = try arguments.optionalInt("status", in: 100 ... 599)
    if [.addHeader, .removeHeader, .modifyHeader].contains(type), headerName.isEmpty {
      throw ToolFailure(message: "`\(typeName)` needs `header_name`.")
    }
    if [.modifyBody, .modifyURL].contains(type), find.isEmpty {
      throw ToolFailure(message: "`\(typeName)` needs `find` (and `replace`).")
    }
    if type == .setStatusCode, status == nil {
      throw ToolFailure(message: "`set_status` needs `status`.")
    }
    let useRegex = try arguments.bool("regex", default: false)
    if useRegex {
      do {
        _ = try NSRegularExpression(pattern: find)
      } catch {
        throw ToolFailure(message: "`find` is not a valid regular expression: \(find)")
      }
    }
    return try RewriteAction(
      type: type,
      phase: phase,
      headerName: headerName,
      headerValue: arguments.string("header_value") ?? "",
      bodyContent: arguments.string("body") ?? "",
      findPattern: find,
      replaceString: arguments.string("replace") ?? "",
      statusCode: UInt(status ?? 200),
      useRegex: useRegex,
    )
  }
}

@dynamicMemberLookup
struct ShownRuleInventory {
  var inventory: RuleInventory
  var choices: RuleDeviceChoices = .init()

  subscript<Value>(dynamicMember keyPath: KeyPath<RuleInventory, Value>) -> Value {
    inventory[keyPath: keyPath]
  }

  func matchesLeft(for rule: MapLocalRule) -> Int? {
    inventory.matchesLeft(for: rule)
  }

  func devices(of id: UUID) -> ShownDeviceLimit? {
    inventory.deviceLimits[id].map { ShownDeviceLimit($0, choices: choices) }
  }

  func folderNote(for id: UUID) -> JSONValue? {
    guard let folderID = inventory.deviceLimits[id]?.folderID else { return nil }
    let name = inventory.folders.first { $0.id == folderID }?.name ?? folderID.uuidString
    return .string("""
      The folder “\(name)” above it chooses the devices of everything in it, so devices chosen for this item count \
      only once that folder has none (set_rule_devices with its id and []) or the item is moved out of it.
      """)
  }
}

extension RuleInventory {
  func rule(id: UUID) -> AnyRule? {
    mapLocal.first { $0.id == id }.map(AnyRule.mapLocal)
      ?? rewrite.first { $0.id == id }.map(AnyRule.rewrite)
      ?? breakpoints.first { $0.id == id }.map(AnyRule.breakpoint)
  }
}
