import Foundation
import LensMCPProtocol
import ProxyEngine

enum RuleRendering {
  static let bodyPreviewLimit = 4096

  static let evaluationNote = """
    Lens applies rules to all traffic through the proxy in this order: the first matching enabled Map Local rule \
    answers the request locally; every matching enabled Rewrite rule then runs in list order; the first matching \
    enabled Breakpoint pauses it while breakpoints are armed. A rule under a Rules folder that is off doesn't \
    apply even when enabled, and a Map Local rule that has used up its match_limit steps aside for the next \
    matching rule or the server; `applies` says whether a rule does. A rule with `devices` applies to those devices' \
    requests only: for the others it doesn't match, and the next rule is tried.
    """

  static func json(
    _ rule: AnyRule,
    viaMCP: Bool,
    folderIsOff: Bool = false,
    folderID: UUID? = nil,
    matchesLeft: Int? = nil,
    devices: ShownDeviceLimit? = nil,
  ) -> JSONValue {
    var fields: [String: JSONValue]
    switch rule {
    case let .breakpoint(rule):
      fields = common(
        kind: "breakpoint",
        id: rule.id,
        name: rule.name,
        enabled: rule.isEnabled,
        match: (rule.matchPattern, rule.matchMode, rule.matchMethod),
      )
      fields["pause_request"] = .bool(rule.interceptRequest)
      fields["pause_response"] = .bool(rule.interceptResponse)

    case let .mapLocal(rule):
      fields = common(
        kind: "map_local",
        id: rule.id,
        name: rule.name,
        enabled: rule.isEnabled,
        match: (rule.matchPattern, rule.matchMode, rule.matchMethod),
      )
      fields["status"] = .integer(rule.statusCode)
      fields["content_type"] = rule.responseContentType.map(JSONValue.string) ?? .null
      fields["headers"] = .array(rule.responseHeaders.map { [.string($0), .string($1)] })
      fields["source"] = .string(rule.responseSource == .inlineBody ? "inline_body" : "local_file")
      if rule.responseSource == .inlineBody {
        let body = rule.responseBody ?? ""
        fields["body"] = .string(String(body.prefix(bodyPreviewLimit)))
        fields["body_truncated"] = .bool(body.count > bodyPreviewLimit)
      }
      if let limit = rule.matchLimit {
        fields["match_limit"] = .integer(limit)
        if let matchesLeft {
          fields["matches_left"] = .integer(matchesLeft)
        }
      }

    case let .rewrite(rule):
      fields = common(
        kind: "rewrite",
        id: rule.id,
        name: rule.name,
        enabled: rule.isEnabled,
        match: (rule.matchPattern, rule.matchMode, rule.matchMethod),
      )
      fields["actions"] = .array(rule.actions.map(action))
    }
    fields["via_mcp"] = .bool(viaMCP)
    fields["applies"] = .bool(rule.isEnabled && !folderIsOff && matchesLeft != 0 && devices?.needsChoice != true)
    fields["folder_id"] = folderID.map { .string($0.uuidString) } ?? .null
    fields["summary"] = .string(summary(rule, matchesLeft: matchesLeft))
    add(devices, to: &fields)
    return .object(fields)
  }

  static func json(_ folder: RuleFolderInfo, devices: ShownDeviceLimit? = nil) -> JSONValue {
    var fields: [String: JSONValue] = [
      "id": .string(folder.id.uuidString),
      "name": .string(folder.name),
      "parent_id": folder.parentID.map { .string($0.uuidString) } ?? .null,
      "enabled": .bool(folder.isEnabled),
      "agent_changes": .bool(folder.isAgentFolder),
    ]
    add(devices, to: &fields)
    return .object(fields)
  }

  static func json(_ device: RuleDevice) -> JSONValue {
    ["device": .string(device.id.rawValue), "name": .string(device.simulator?.description ?? device.client.name)]
  }

  private static func add(_ limit: ShownDeviceLimit?, to fields: inout [String: JSONValue]) {
    guard let limit else { return }
    fields["devices"] = .array(limit.devices.map(json))
    fields["devices_set_by_folder"] = limit.folderID.map { .string($0.uuidString) }
    if limit.needsChoice {
      fields["devices_note"] = .string(chooseAgainNote)
    }
  }

  static let chooseAgainNote = """
    It is limited to devices that aren't on this Mac: its simulators were deleted, or it was limited on another Mac. \
    It applies to no request until its devices are chosen again with set_rule_devices.
    """

  static func summary(_ rule: AnyRule, matchesLeft: Int? = nil) -> String {
    switch rule {
    case let .breakpoint(rule):
      let phases = [rule.interceptRequest ? "request" : nil, rule.interceptResponse ? "response" : nil]
        .compactMap(\.self)
        .joined(separator: " and ")
      return "\(target(rule.matchMethod, rule.matchPattern)) → pause \(phases)"

    case let .mapLocal(rule):
      let source = rule.responseSource == .inlineBody ? "inline body" : "local file"
      let details = [rule.responseContentType, source].compactMap(\.self).joined(separator: ", ")
      let respond = "\(target(rule.matchMethod, rule.matchPattern)) → respond \(rule.statusCode) (\(details))"
      guard let limit = rule.matchLimit else { return respond }
      guard let left = matchesLeft else { return "\(respond) · answers \(limit)" }
      return left == 0 ? "\(respond) · used up" : "\(respond) · \(left) of \(limit) left"

    case let .rewrite(rule):
      let actions = rule.actions.map { action in
        "\(phrase(action)) (\(action.phase.rawValue))"
      }
      let count = rule.actions.count == 1 ? "1 action" : "\(rule.actions.count) actions"
      return "\(target(rule.matchMethod, rule.matchPattern)) → \(count): \(actions.joined(separator: ", "))"
    }
  }

  static let actionTypeNames: [(String, RewriteActionType)] = [
    ("add_header", .addHeader),
    ("remove_header", .removeHeader),
    ("modify_header", .modifyHeader),
    ("replace_body", .replaceBody),
    ("modify_body", .modifyBody),
    ("modify_url", .modifyURL),
    ("set_status", .setStatusCode),
  ]

  static func name(of type: RewriteActionType) -> String {
    actionTypeNames.first { $0.1 == type }?.0 ?? type.rawValue
  }

  private static func common(
    kind: String,
    id: UUID,
    name: String,
    enabled: Bool,
    match: (pattern: String?, mode: MatchMode, method: String?),
  ) -> [String: JSONValue] {
    [
      "id": .string(id.uuidString),
      "kind": .string(kind),
      "name": .string(name),
      "enabled": .bool(enabled),
      "match": [
        "pattern": match.pattern.map(JSONValue.string) ?? .null,
        "mode": .string(match.mode.rawValue),
        "method": match.method.map(JSONValue.string) ?? .null,
      ],
    ]
  }

  private static func action(_ action: RewriteAction) -> JSONValue {
    var fields: [String: JSONValue] = [
      "type": .string(name(of: action.type)),
      "phase": .string(action.phase.rawValue),
    ]
    switch action.type {
    case .addHeader, .modifyHeader:
      fields["header_name"] = .string(action.headerName)
      fields["header_value"] = .string(action.headerValue)

    case .removeHeader:
      fields["header_name"] = .string(action.headerName)

    case .replaceBody:
      fields["body"] = .string(action.bodyContent)

    case .modifyBody, .modifyURL:
      fields["find"] = .string(action.findPattern)
      fields["replace"] = .string(action.replaceString)
      fields["regex"] = .bool(action.useRegex)

    case .setStatusCode:
      fields["status"] = .integer(Int(action.statusCode))
    }
    return .object(fields)
  }

  private static func phrase(_ action: RewriteAction) -> String {
    switch action.type {
    case .addHeader: "add header \(action.headerName)"
    case .removeHeader: "remove header \(action.headerName)"
    case .modifyHeader: "set header \(action.headerName)"
    case .replaceBody: "replace body"
    case .modifyBody: "modify body"
    case .modifyURL: "modify URL"
    case .setStatusCode: "set status \(action.statusCode)"
    }
  }

  private static func target(_ method: String?, _ pattern: String?) -> String {
    "\(method ?? "ANY") \(pattern ?? "any URL")"
  }
}

struct ShownDeviceLimit {
  var devices: [RuleDevice]
  var folderID: UUID?
  var needsChoice: Bool

  init(_ limit: DeviceLimit, choices: RuleDeviceChoices) {
    devices = limit.devices.map(choices.current)
    folderID = limit.folderID
    needsChoice = choices.needsChoice(limit.devices)
  }
}
