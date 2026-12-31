import DesignTokens
import ProxyEngine
import SwiftUI
import TooltipUI

public struct AppliedRulesButton: View {
  let rules: [AppliedRule]

  public init(rules: [AppliedRule]) {
    self.rules = rules
  }

  @State private var isListPresented = false
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.ruleLinks) private var ruleLinks

  static func kinds(of rules: [AppliedRule]) -> [AppliedRule.Kind] {
    AppliedRule.Kind.displayOrder.filter { kind in
      rules.contains { $0.kind == kind }
    }
  }

  public var body: some View {
    Button {
      isListPresented = true
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        ForEach(Self.kinds(of: rules), id: \.self) { kind in
          Image(systemName: kind.glyph)
            .font(.system(size: 9))
            .foregroundStyle(kind.tint)
        }
        Text("Rules")
          .foregroundStyle(.secondary)
        Text("\(rules.count)")
          .fontWeight(.semibold)
          .monospacedDigit()
      }
      .font(.appCaption)
      .lineLimit(1)
      .frame(height: 22)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip("Show the rules applied to this request")
    .accessibilityLabel("Rules Applied")
    .accessibilityValue(Text(verbatim: String(rules.count)))
    .accessibilityIdentifier("transactionAppliedRules")
    .popover(isPresented: $isListPresented, arrowEdge: .bottom) {
      AppliedRulesList(rules: rules, ruleLinks: ruleLinks) { ruleTapped($0) }
    }
    .onChange(of: isEnabled) { isListPresented = isListPresented && isEnabled }
  }

  private func ruleTapped(_ ruleID: UUID) {
    guard isListPresented else { return }
    isListPresented = false
    ruleLinks?.open(ruleID)
  }
}

struct AppliedRulesList: View {
  static let minWidth: CGFloat = 220
  static let maxWidth: CGFloat = 420
  static let maxHeight: CGFloat = 400

  let rules: [AppliedRule]
  let ruleLinks: RuleLinks?
  let open: (UUID) -> Void

  var body: some View {
    AppliedRuleRows(rules: rules, links: RuleLink.acted(rules, links: ruleLinks), switches: switches, open: open)
  }

  private var switches: [UUID: RuleLinks.Switch] {
    guard let ruleLinks else { return [:] }
    let ids = Set(rules.map(\.ruleID))
    return Dictionary(uniqueKeysWithValues: ids.compactMap { id in ruleLinks.ruleSwitch(id).map { (id, $0) } })
  }
}

private struct AppliedRuleRows: View {
  let rules: [AppliedRule]
  let links: [RuleLink]
  let switches: [UUID: RuleLinks.Switch]
  let open: (UUID) -> Void
  @State private var highlight: RuleLinkHighlight = .init()

  var body: some View {
    ScrollViewReader { scroller in
      ScrollView {
        rows
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(
        minWidth: AppliedRulesList.minWidth,
        maxWidth: AppliedRulesList.maxWidth,
        maxHeight: AppliedRulesList.maxHeight,
      )
      .ruleLinkKeys(
        links,
        highlight: highlight,
        onMove: { scroller.scrollTo($0) },
        pressSwitch: { switches[$0]?.press() },
        open: open,
      )
    }
  }

  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Rules Applied")
        .font(.appHeadline)
        .padding(.horizontal, RuleLinkRow.bleed)
        .padding(.vertical, AppLayout.Padding.xs)
      ForEach(Array(zip(links, rules)), id: \.0.id) { link, rule in
        RuleLinkRow(
          link,
          highlight: highlight,
          detail: Text("\(rule.kind.label) · \(rule.phase.label)")
            .font(.appCaption)
            .foregroundStyle(.secondary),
          spoken: [rule.phase.label],
          ruleSwitch: switches[rule.ruleID],
          open: open,
        )
        .accessibilityIdentifier("appliedRuleRow")
      }
    }
    .padding(AppLayout.Padding.sm)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
