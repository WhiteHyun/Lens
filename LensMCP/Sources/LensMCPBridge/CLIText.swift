import Foundation
import LensMCPProtocol

enum CLIText {
  static func status(_ json: JSONValue) -> String? {
    guard let version = json["lens_version"]?.stringValue else { return nil }
    var lines = ["Lens \(version)"]
    if let proxy = json["proxy"] {
      let endpoint = proxy["endpoint"]?.stringValue.map { " at \($0)" } ?? ""
      lines.append(proxy["running"] == true ? "Proxy: running\(endpoint)" : "Proxy: stopped")
      if let isOn = proxy["system_proxy"]?.boolValue {
        lines.append("System proxy: \(isOn ? "on" : "off")")
      }
    }
    if let capture = json["capture"] {
      let count = capture["transactions"]?.intValue ?? 0
      let flags = [
        capture["paused"] == true ? "paused" : nil,
        capture["recording"] == true ? "recording" : nil,
      ].compactMap(\.self)
      lines.append("Capture: " + ([plural(count, "transaction")] + flags).joined(separator: ", "))
      if let latest = capture["latest_transaction_id"]?.stringValue {
        lines.append("Latest transaction: \(latest)")
      }
    }
    if let paused = json["breakpoints"]?["paused"]?.intValue {
      lines.append("Paused at breakpoints: \(paused)")
    }
    if let devices = json["devices"]?.arrayValue, !devices.isEmpty {
      lines.append("Devices:")
      lines += columns(devices.map { device in
        ["  " + (device["name"]?.stringValue ?? ""), device["device"]?.stringValue ?? ""]
      }, padded: [0])
    }
    return lines.joined(separator: "\n")
  }

  static func traffic(_ json: JSONValue) -> String? {
    guard let rows = json["transactions"]?.arrayValue else { return nil }
    guard !rows.isEmpty else { return "No matching traffic." }
    let table = rows.map { row in
      [
        row["method"]?.stringValue ?? "",
        row["status"]?.intValue.map(String.init) ?? row["state"]?.stringValue ?? "",
        row["duration_ms"]?.intValue.map { "\($0) ms" } ?? "—",
        row["url"]?.stringValue ?? "",
        row["id"]?.stringValue ?? "",
      ]
    }
    var lines = columns(table, rightAligned: [1, 2])
    if let before = json["next_before"]?.stringValue {
      lines.append("More: lens traffic --before \(before)")
    }
    return lines.joined(separator: "\n")
  }

  static func rules(_ json: JSONValue) -> String? {
    guard let rules = json["rules"]?.arrayValue else { return nil }
    let armed = json["breakpoints_armed"] == true ? "armed" : "disarmed"
    let header = "Space: \(json["space"]?.stringValue ?? "?") (breakpoints \(armed))"
    guard !rules.isEmpty else { return header + "\nNo rules." }
    let folders = Dictionary(
      (json["folders"]?.arrayValue ?? []).compactMap { folder in
        folder["id"]?.stringValue.map { ($0, folder["name"]?.stringValue ?? "") }
      },
      uniquingKeysWith: { first, _ in first },
    )
    let table = rules.map { rule in
      let enabled = rule["enabled"] == true
      let chooseAgain = rule["devices_note"]?.stringValue != nil
      let whyNot = chooseAgain ? "on (choose devices again)" : "on (folder off)"
      let state = enabled ? (rule["applies"] == false ? whyNot : "on") : "off"
      let folder = rule["folder_id"]?.stringValue.flatMap { folders[$0] }.map { " [\($0)]" } ?? ""
      var summary = rule["summary"]?.stringValue ?? ""
      if let devices = deviceNames(rule) {
        summary += " · only \(devices)"
      }
      return [
        state,
        kindNames[rule["kind"]?.stringValue ?? ""] ?? rule["kind"]?.stringValue ?? "",
        (rule["name"]?.stringValue ?? "") + folder,
        summary,
        rule["id"]?.stringValue ?? "",
      ]
    }
    return ([header] + columns(table, padded: [0, 1])).joined(separator: "\n")
  }

  static func switched(_ json: JSONValue, on: Bool) -> String? {
    guard let name = (json["rule"] ?? json["folder"])?["name"]?.stringValue else { return nil }
    return "Turned \(on ? "on" : "off") “\(name)”."
  }

  static func limited(_ json: JSONValue) -> String? {
    guard let item = json["rule"] ?? json["folder"], let name = item["name"]?.stringValue else { return nil }
    let line =
      if item["devices_note"]?.stringValue != nil {
        "“\(name)” applies to no request until its devices are chosen again on this Mac."
      } else {
        deviceNames(item).map { "“\(name)” applies to \($0) only." } ?? "“\(name)” applies to every device."
      }
    return [line, json["note"]?.stringValue].compactMap(\.self).joined(separator: "\n")
  }

  private static func deviceNames(_ item: JSONValue) -> String? {
    guard let devices = item["devices"]?.arrayValue, !devices.isEmpty else { return nil }
    return devices.map { device in
      let id = device["device"]?.stringValue ?? ""
      let name = device["name"]?.stringValue ?? id
      return id.hasPrefix("simulator:") ? name : "\(name) (\(id))"
    }
    .joined(separator: ", ")
  }

  static func exported(_ summary: JSONValue?, path: String) -> String {
    let rules = summary?["rule_count"]?.intValue ?? 0
    let folders = summary?["folder_count"]?.intValue ?? 0
    let what = folders == 0 ? plural(rules, "rule") : "\(plural(rules, "rule")) and \(plural(folders, "folder"))"
    return "Exported \(what) to \(path)."
  }

  static func imported(_ json: JSONValue) -> String? {
    guard let folder = json["folder"], let count = json["rule_count"]?.intValue else { return nil }
    var lines = ["Imported \(plural(count, "rule")) into “\(folder["name"]?.stringValue ?? "")”, switched off."]
    if let id = folder["id"]?.stringValue {
      lines.append("Turn it on with: lens rules enable \(id)")
    }
    if let local = json["local_file_rules"]?.arrayValue?.compactMap(\.stringValue), !local.isEmpty {
      lines.append("These Map Local rules answer from a file that may not be on this Mac: " + local.joined(separator: ", "))
    }
    return lines.joined(separator: "\n")
  }

  static func sessions(_ json: JSONValue) -> String? {
    guard let sessions = json["sessions"]?.arrayValue else { return nil }
    var rows = sessions.map { session in
      [
        session["name"]?.stringValue ?? "",
        session["kind"]?.stringValue ?? "",
        plural(session["transactions"]?.intValue ?? 0, "transaction"),
        session["id"]?.stringValue ?? "",
      ]
    }
    if let recording = json["recording"], !recording.isNull {
      rows.insert([
        recording["name"]?.stringValue ?? "",
        "recording now",
        plural(recording["transactions"]?.intValue ?? 0, "transaction"),
        recording["id"]?.stringValue ?? "",
      ], at: 0)
    }
    guard !rows.isEmpty else { return "No saved sessions." }
    return columns(rows, padded: [0, 1]).joined(separator: "\n")
  }

  static func tools() -> String {
    let control = Set(LensToolCatalog.controlTools.map(\.name))
    let table = (LensToolCatalog.tools + LensToolCatalog.controlTools).map { tool in
      let tiers = [
        control.contains(tool.name) ? "(Control)" : nil,
        LensToolCatalog.fullToolNames.contains(tool.name) ? "(full tool set)" : nil,
      ].compactMap(\.self)
      return [tool.name, ([tool.title ?? ""] + tiers).joined(separator: " ")]
    }
    return columns(table, padded: [0]).joined(separator: "\n")
  }

  private static let kindNames = ["map_local": "Map Local", "rewrite": "Rewrite", "breakpoint": "Breakpoint"]

  private static func columns(_ rows: [[String]], rightAligned: Set<Int> = [], padded: Set<Int> = []) -> [String] {
    let aligned = rightAligned.union(padded).union([0])
    let widths = rows.first.map { first in
      first.indices.map { column in rows.map { $0[column].count }.max() ?? 0 }
    } ?? []
    return rows.map { row in
      row.enumerated().map { column, cell in
        guard aligned.contains(column), column < row.count - 1 || rightAligned.contains(column) else { return cell }
        let padding = String(repeating: " ", count: widths[column] - cell.count)
        return rightAligned.contains(column) ? padding + cell : cell + padding
      }
      .joined(separator: "  ")
    }
  }

  private static func plural(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
  }
}
