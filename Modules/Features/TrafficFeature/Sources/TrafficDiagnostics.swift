import ButtonsUI
import DesignTokens
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SwiftUI
import TransactionDetailUI

nonisolated struct TrafficRuleCheck: Identifiable, Sendable {
  enum Result: Equatable {
    case off
    case folder
    case disarmed
    case noAction
    case noSource
    case spent
    case chooseDevice
    case device
    case method
    case url
    case matches
    case preceded

    var label: String {
      switch self {
      case .off: String(localized: "Rule is off")
      case .folder: String(localized: "Folder is off")
      case .disarmed: String(localized: "Breakpoints are disarmed")
      case .noAction: String(localized: "No active action")
      case .noSource: String(localized: "Response source is missing")
      case .spent: String(localized: "Match limit reached")
      case .chooseDevice: String(localized: "Choose Device Again")
      case .device: String(localized: "Device differs")
      case .method: String(localized: "Method differs")
      case .url: String(localized: "URL does not match")
      case .matches: String(localized: "Conditions match")
      case .preceded: String(localized: "An earlier Map Local rule matches")
      }
    }
  }

  let id: UUID
  let name: String
  let kind: AppliedRule.Kind
  let pattern: String
  let result: Result

  static func evaluate(
    _ snapshot: RulesSnapshot,
    url: String,
    method: String,
    sentBy sender: TrafficClientID,
  ) -> [Self] {
    var checks = [Self]()
    func inspect(
      _ id: UUID,
      _ name: String,
      _ kind: AppliedRule.Kind,
      _ enabled: Bool,
      _ pattern: String?,
      _ mode: MatchMode,
      _ expected: String?,
      gate: Result? = nil,
      preceded: Bool = false,
    ) {
      let devices = snapshot.tree.devices(of: .rule(id))
      let result: Result =
        if !enabled {
          .off
        } else if snapshot.inactiveRuleIDs.contains(id) {
          .folder
        } else if let gate {
          gate
        } else if devices?.isEmpty == true {
          .chooseDevice
        } else if let devices, !devices.contains(where: { $0.id == sender }) {
          .device
        } else if let expected, !expected.isEmpty, expected.uppercased() != method.uppercased() {
          .method
        } else if let pattern, !pattern.isEmpty, !PatternMatcher.matches(fullURL: url, pattern: pattern, mode: mode) {
          .url
        } else {
          preceded ? .preceded : .matches
        }
      let caption = [expected, pattern].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ")
      checks.append(Self(id: id, name: name, kind: kind, pattern: caption.isEmpty ? "*" : caption, result: result))
    }
    for rule in snapshot.breakpoints {
      let gate: Result? = !snapshot.isBreakpointArmed
        ? .disarmed
        : (!rule.interceptRequest && !rule.interceptResponse ? .noAction : nil)
      inspect(rule.id, rule.name, .breakpoint, rule.isEnabled, rule.matchPattern, rule.matchMode, rule.matchMethod, gate: gate)
    }
    var answered = false
    for rule in snapshot.mapLocal {
      let gate: Result? = !rule.hasValidResponseSource ? .noSource : (snapshot.matchesLeft(for: rule) == 0 ? .spent : nil)
      inspect(
        rule.id,
        rule.name,
        .mapLocal,
        rule.isEnabled,
        rule.matchPattern,
        rule.matchMode,
        rule.matchMethod,
        gate: gate,
        preceded: answered,
      )
      if checks.last?.result == .matches {
        answered = true
      }
    }
    for rule in snapshot.rewrite {
      inspect(
        rule.id,
        rule.name,
        .rewrite,
        rule.isEnabled,
        rule.matchPattern,
        rule.matchMode,
        rule.matchMethod,
        gate: rule.actions.contains(where: \.isActionable) ? nil : .noAction,
      )
    }
    return checks
  }
}

struct TrafficRulesView: View {
  let row: HttpTransaction
  let open: (UUID) -> Void
  @Environment(\.ruleEditorRules) private var rules
  @Environment(\.ruleLinks) private var ruleLinks
  @State private var checks: [TrafficRuleCheck]?

  var body: some View {
    TrafficRuleRows(
      row: row,
      hits: RuleLink.acted(row.appliedRules, links: ruleLinks),
      checks: checks,
      place: ruleLinks == nil ? nil : .activeSpace,
      open: open,
    )
    .task(id: row.id) { await checkRules() }
  }

  private func checkRules() async {
    guard row.isHTTPS, !row.isUninspectedTunnel, let rules else { checks = []; return }
    let url = PatternMatcher.constructFullURL(host: row.host, uri: row.url.absoluteString)
    let method = row.method
    let sender = row.clientID
    for await snapshot in rules.snapshots() {
      let result = await Task.detached(priority: .utility) {
        TrafficRuleCheck.evaluate(snapshot, url: url, method: method, sentBy: sender)
      }.value
      guard !Task.isCancelled else { return }
      checks = result
    }
  }
}

private struct TrafficRuleRows: View {
  let row: HttpTransaction
  let hits: [RuleLink]
  let checks: [TrafficRuleCheck]?
  let place: RuleLinks.Place?
  let open: (UUID) -> Void
  @State private var highlight: RuleLinkHighlight = .init()

  var body: some View {
    let current = canCheck ? (checks ?? []).map { $0.link(place: place) } : []
    ScrollViewReader { scroller in
      ScrollView {
        VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
          Text(verbatim: TransactionCopyService.methodAndPath(for: row)).font(.appMono)
          Text("Applied at Capture").font(.appHeadline)
          if hits.isEmpty {
            Text("No rule hits recorded").foregroundStyle(.secondary)
          } else {
            hitRows
          }
          Divider()
          Text("Check Current Rules").font(.appHeadline)
          Text("Today’s rules and remaining counts may differ from the capture. Only matching conditions are checked.")
            .foregroundStyle(.secondary)
          if !canCheck {
            Text("Rule checks require an inspected HTTPS request.")
          } else if let checks {
            if checks.isEmpty {
              Text("No rules in this Space")
            } else {
              checkRows(Array(zip(current, checks)))
            }
          } else {
            ProgressView().controlSize(.small)
          }
        }
        .font(.appBody)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppLayout.Padding.lg)
      }
      .ruleLinkKeys(hits + current, highlight: highlight, onMove: { scroller.scrollTo($0) }, open: open)
    }
  }

  private var canCheck: Bool {
    row.isHTTPS && !row.isUninspectedTunnel
  }

  private var hitRows: some View {
    VStack(spacing: 0) {
      ForEach(Array(zip(hits, row.appliedRules)), id: \.0.id) { link, hit in
        RuleLinkRow(
          link,
          highlight: highlight,
          trailing: Text(verbatim: hit.phase.label),
          spoken: [hit.phase.label],
          open: open,
        )
        .accessibilityIdentifier("ruleHitRow")
      }
    }
    .padding(.horizontal, -RuleLinkRow.bleed)
  }

  private func checkRows(_ rows: [(RuleLink, TrafficRuleCheck)]) -> some View {
    LazyVStack(spacing: 0) {
      ForEach(rows, id: \.0.id) { link, check in
        RuleLinkRow(
          link,
          highlight: highlight,
          detail: Text(verbatim: check.pattern).font(.appMonoSmall).foregroundStyle(.secondary),
          trailing: Text(verbatim: check.result.label)
            .foregroundStyle(check.result == .matches ? Color.green : .secondary),
          spoken: [check.pattern, check.result.label],
          open: open,
        )
        .accessibilityIdentifier("ruleCheckRow")
      }
    }
    .padding(.horizontal, -RuleLinkRow.bleed)
  }
}

extension TrafficRuleCheck {
  func link(place: RuleLinks.Place?) -> RuleLink {
    RuleLink(id: .current(id), ruleID: id, kind: kind, name: name, place: place)
  }
}

nonisolated enum TrafficReport {
  static func body(_ source: TrafficJSON) -> String {
    guard let bytes = source.body, !bytes.isEmpty else { return "—" }
    guard let root = source.decode() else { return "[omitted]" }
    var budget = 180
    func sanitize(_ value: Any, key: String, depth: Int) -> Any {
      budget -= 1
      guard depth < 8, budget > 0 else { return "[…]" }
      if let dictionary = value as? [String: Any] {
        var output = [String: Any]()
        for key in dictionary.keys.sorted().prefix(48) {
          guard budget > 0 else { output["…"] = "[…]"; break }
          let safeKey = key.range(of: #"^[a-zA-Z_][a-zA-Z_0-9-]{0,39}$"#, options: .regularExpression) != nil
          let label = safeKey ? key : "field_\(output.count)"
          if
            key.range(
              of: "token|auth|cookie|pass|secret|key|session|credential|signature",
              options: [.caseInsensitive, .regularExpression],
            ) != nil {
            output[label] = "[redacted]"
          } else if let child = dictionary[key] {
            output[label] = sanitize(child, key: key, depth: depth + 1)
          }
        }
        if dictionary.count > 48 {
          output["…"] = "[…]"
        }
        return output
      }
      if let array = value as? [Any] {
        var result = array.prefix(3).map { sanitize($0, key: "", depth: depth + 1) }
        if array.count > 3 {
          result.append("[…]")
        }
        return result
      }
      if value is NSNull {
        return NSNull()
      }
      if
        ["success", "ok"].contains(key.lowercased()), let number = value as? NSNumber,
        CFGetTypeID(number) == CFBooleanGetTypeID() {
        return number
      }
      if
        ["code", "errorcode", "error_code"].contains(key.lowercased()), let code = value as? String,
        code.range(of: #"^[A-Z][A-Z_]{1,39}$"#, options: .regularExpression) != nil {
        return code
      }
      return "[redacted]"
    }
    guard
      let data = try? JSONSerialization.data(
        withJSONObject: sanitize(root, key: "", depth: 0),
        options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed],
      )
    else { return "[omitted]" }
    return String(decoding: data, as: UTF8.self)
  }

  @MainActor
  private static func safeTitle(_ row: HttpTransaction) -> String {
    guard !row.isUninspectedTunnel else { return "CONNECT [host]" }
    let title = TransactionCopyService.methodAndPath(for: row, idPlaceholder: ":id")
    var sensitive = false
    return title.split(separator: "/", omittingEmptySubsequences: false).enumerated().map { index, part in
      guard index != 0 else { return String(part) }
      let value = String(part)
      defer {
        sensitive = ["token", "key", "invite", "secret", "reset", "verify", "session", "password"].contains(value.lowercased())
      }
      if sensitive || value.count > 32 || value.range(of: #"[^a-zA-Z0-9_:.~-]"#, options: .regularExpression) != nil {
        return ":id"
      }
      return value
    }.joined(separator: "/")
  }

  @MainActor
  static func draft(_ row: HttpTransaction) async -> String {
    let title = safeTitle(row)
    let status = row.statusCode.map { String($0) } ?? "—"
    let elapsed = row.duration.map { "\(Int(max(0, $0) * 1000)) ms" } ?? "—"
    let time = row.startTime.ISO8601Format()
    let request = TrafficJSON(row.requestBody, headers: row.requestHeaders)
    let response = TrafficJSON(row.responseBody, headers: row.responseHeaders ?? [])
    return await Task.detached(priority: .utility) {
      let fence = String(repeating: "\u{60}", count: 3)
      return """
        ### \(title)
        - HTTP \(status) · \(elapsed)
        - \(time)

        #### Request
        \(fence)json
        \(body(request))
        \(fence)

        #### Response
        \(fence)json
        \(body(response))
        \(fence)
        """
    }.value
  }
}

struct TrafficReportView: View {
  let row: HttpTransaction
  @Environment(\.trafficBodyLoader) private var loader
  @Environment(\.dismiss) private var dismiss
  @State private var draft = ""
  @State private var unavailable = false

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Text(
        "Review the path, field names, error codes and success flags before copying. Other values are masked. Headers and queries are excluded."
      )
      .font(.appBody).foregroundStyle(.secondary)
      if unavailable {
        Text("The captured body is no longer available.")
      } else {
        TextEditor(text: $draft)
          .font(.appMono)
          .accessibilityIdentifier("trafficReportDraft")
          .overlay { RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md).strokeBorder(Color.lensBorderDefault) }
      }
      Spacer(minLength: 0)
      HStack {
        Spacer()
        Button("Copy Debug Report") {
          TransactionCopyService.copyText(draft)
          dismiss()
        }
        .buttonStyle(.lensPrimary)
        .disabled(draft.isEmpty)
      }
    }
    .padding(AppLayout.Padding.lg)
    .task(id: row.id) {
      guard await loader.load(row) else { unavailable = true; return }
      let report = await TrafficReport.draft(row)
      guard !Task.isCancelled else { return }
      draft = report
    }
  }
}
