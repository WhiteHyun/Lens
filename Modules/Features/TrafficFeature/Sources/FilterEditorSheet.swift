import AlertUI
import ButtonsUI
import DesignTokens
import ProxyEngine
import SwiftUI
import TooltipUI

struct FilterEditorSheet: View {
  @Binding var filter: TrafficFilter
  @Environment(\.dismiss) private var dismiss
  @State private var draft: TrafficFilter
  @FocusState private var focusedRule: FilterRule.ID?

  init(filter: Binding<TrafficFilter>) {
    _filter = filter
    _draft = State(initialValue: filter.wrappedValue.editorDraft)
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        Text("Advanced Filters")
          .font(.title2.weight(.semibold))
        Text("Narrow the current search and scope with additional conditions.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(AppLayout.Padding.xl)

      Divider()

      ScrollViewReader { scroll in
        ScrollView {
          VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
            commonFilters
            Divider()
            conditions
          }
          .padding(AppLayout.Padding.xl)
        }
        .onChange(of: focusedRule) { _, rule in
          guard let rule else { return }
          scroll.scrollTo(rule)
        }
      }

      Divider()

      HStack {
        Button("Clear advanced filters") { clearButtonTapped() }
          .buttonStyle(.lensQuiet)
          .disabled(!hasDraftFilters)
          .accessibilityIdentifier("clearDraftAdvancedFilters")

        Spacer()

        Button("Cancel") { dismiss() }
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("cancelAdvancedFilters")
        Button("Apply") {
          filter.apply(draft)
          dismiss()
        }
        .buttonStyle(.lensPrimary)
        .keyboardShortcut(.defaultAction)
        .disabled(draft.rules.contains { $0.validationMessage != nil })
        .accessibilityIdentifier("applyAdvancedFilters")
      }
      .padding(AppLayout.Padding.lg)
    }
    .frame(width: 620, height: 560)
    .onAppear { Task { @MainActor in focusedRule = draft.rules.last?.id } }
  }

  private var commonFilters: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Picker("Response type", selection: contentTypeSelection) {
        Text("All types").tag(-1)
        ForEach(Array(ContentType.filterOptions.enumerated()), id: \.offset) { index, type in
          Text(type.label).tag(index)
        }
      }
      .accessibilityIdentifier("advancedContentType")

      Toggle("Only requests that hit a breakpoint", isOn: $draft.showOnlyBreakpointed)
        .toggleStyle(.lensCheckbox)
        .accessibilityIdentifier("advancedBreakpointOnly")

      HStack(spacing: AppLayout.Padding.sm) {
        Text("Add preset:")
          .font(.caption)
          .foregroundStyle(.secondary)
        Button("WebSocket") { addBooleanCondition(.isWebSocket) }
          .accessibilityIdentifier("addWebSocketFilter")
        Button("HTTPS") { addBooleanCondition(.isHTTPS) }
          .accessibilityIdentifier("addHTTPSFilter")
        Button("Sent by Lens") { addBooleanCondition(.isSentByLens) }
          .accessibilityIdentifier("addSentByLensFilter")
        Button("Duplicates") { addBooleanCondition(.isDuplicate) }
          .accessibilityIdentifier("addDuplicateFilter")
        Button("N+1 Calls") { addBooleanCondition(.isNPlusOne) }
          .accessibilityIdentifier("addNPlusOneFilter")
      }
      .buttonStyle(.lensQuiet)
      .allowsWindowActivationEvents(false)
    }
    .font(.callout)
  }

  private var conditions: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      HStack {
        Text("Conditions")
          .font(.headline)
        Spacer()
        Button("Add condition", systemImage: "plus") { addConditionButtonTapped() }
          .buttonStyle(.lensQuiet)
          .allowsWindowActivationEvents(false)
          .accessibilityIdentifier("addFilterCondition")
      }

      if draft.rules.isEmpty {
        Text("Add a URL, method, status, or other condition to focus the traffic list.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }

      ForEach(Array(draft.rules.enumerated()), id: \.element.id) { index, rule in
        if index > 0 {
          HStack {
            Text("Previous result")
              .font(.caption)
              .foregroundStyle(.secondary)
            Picker("Combine with next condition", selection: ruleBinding(for: draft.rules[index - 1]).combinator) {
              ForEach(FilterCombinator.allCases) { combinator in
                Text(combinator.rawValue).tag(combinator)
              }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 132)
            .accessibilityIdentifier("filterCombinator-\(index - 1)")
            Text("this condition")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        FilterConditionRow(rule: ruleBinding(for: rule), index: index, focus: $focusedRule) {
          draft.removeRule(id: rule.id)
        }
        .id(rule.id)
      }

      if draft.rules.count > 1 {
        VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
          Text("Conditions combine from top to bottom; each AND / OR uses the previous result.")
          if let expression {
            Text(expression)
              .monospaced()
              .textSelection(.enabled)
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("advancedFilterExpression")
      }
    }
  }

  private var contentTypeSelection: Binding<Int> {
    Binding(
      get: { ContentType.filterOptions.firstIndex { $0 == draft.contentTypeFilter } ?? -1 },
      set: { index in
        draft.contentTypeFilter = ContentType.filterOptions.indices.contains(index)
          ? ContentType.filterOptions[index]
          : nil
      },
    )
  }

  private var hasDraftFilters: Bool {
    draft.rules.contains { !$0.isBlank } || draft.contentTypeFilter != nil || draft.showOnlyBreakpointed
  }

  private func ruleBinding(for rule: FilterRule) -> Binding<FilterRule> {
    Binding(
      get: { draft.rules.first { $0.id == rule.id } ?? rule },
      set: { updated in
        guard let index = draft.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        draft.rules[index] = updated
      },
    )
  }

  private var expression: String? {
    let rules = draft.withoutBlankRules.rules
    guard let first = rules.first, rules.count > 1 else { return nil }
    return rules.dropFirst().enumerated().reduce(first.label) { result, pair in
      "(\(result) \(rules[pair.offset].combinator.rawValue) \(pair.element.label))"
    }
  }

  private func clearButtonTapped() {
    draft.rules = [.blank]
    draft.contentTypeFilter = nil
    draft.showOnlyBreakpointed = false
    focusedRule = draft.rules.last?.id
  }

  private func addConditionButtonTapped() {
    let rule = FilterRule.blank
    draft.rules.append(rule)
    focusedRule = rule.id
  }

  private func addBooleanCondition(_ property: FilterProperty) {
    guard !draft.rules.contains(where: { $0.property == property && $0.operator == .isTrue }) else { return }
    if let last = draft.rules.last, last.isBlank {
      draft.rules.removeLast()
    }
    draft.rules.append(FilterRule(property: property, operator: .isTrue))
  }
}

private struct FilterConditionRow: View {
  @Binding var rule: FilterRule
  let index: Int
  let focus: FocusState<FilterRule.ID?>.Binding
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.sm) {
        Text("\(index + 1)")
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(width: 16)
        Picker("Property", selection: $rule.property) {
          ForEach(Self.rowProperties) { property in
            Text(property.label).tag(property)
          }
          Divider()
          ForEach(Self.searchProperties) { property in
            Text(property.label).tag(property)
          }
        }
        .labelsHidden()
        .frame(width: 150, alignment: .leading)
        .accessibilityIdentifier("filterProperty-\(index)")
        .onChange(of: rule.property) { _, property in
          rule.operator = property.searchField == nil
            ? FilterOperator.availableOperators(for: property.propertyType)[0]
            : .contains
          rule.value = ""
          focus.wrappedValue = rule.id
        }

        Picker("Comparison", selection: $rule.operator) {
          ForEach(availableOperators) { comparison in
            Text(comparison.label).tag(comparison)
          }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("filterOperator-\(index)")

        Button("Remove condition", systemImage: "minus.circle", action: onRemove)
          .labelStyle(.iconOnly)
          .buttonStyle(.plain)
          .allowsWindowActivationEvents(false)
          .foregroundStyle(.secondary)
          .lensTooltip("Remove condition \(index + 1)")
          .accessibilityIdentifier("removeFilterCondition-\(index)")
      }

      if rule.property.propertyType != .boolean {
        TextField("", text: $rule.value)
          .textFieldStyle(.lensField(font: .callout.monospaced()))
          .focused(focus, equals: rule.id)
          .accessibilityLabel("Condition \(index + 1) value")
          .accessibilityIdentifier("filterValue-\(index)")
        Text(valueHint)
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      if let error = rule.validationMessage {
        Label(error, systemImage: "exclamationmark.circle")
          .font(.caption)
          .foregroundStyle(.orange)
          .accessibilityIdentifier("filterValidation-\(index)")
      }
    }
    .padding(AppLayout.Padding.md)
    .background(Color("AppSurfaceSecondary", bundle: .main), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
  }

  private static let rowProperties: [FilterProperty] = FilterProperty.allCases.filter { $0.searchField == nil }
  private static let searchProperties: [FilterProperty] = FilterProperty.allCases.filter { $0.searchField != nil }

  private var availableOperators: [FilterOperator] {
    let operators = FilterOperator.availableOperators(for: rule.property.propertyType)
    return rule.property == .status ? operators + FilterOperator.availableOperators(for: .numeric) : operators
  }

  private var valueHint: String {
    if rule.operator.isRegularExpression {
      return String(localized: "Regular expression, e.g. ^/v[0-9]+/users; add (?-i) to match case")
    }
    return switch rule.property {
    case .method: String(localized: "HTTP method, e.g. GET or POST")

    case .status: String(localized: "HTTP status, e.g. 404; use starts with 4 for 4XX")

    case .host: String(localized: "Host, e.g. api.example.com")

    case .path: String(localized: "Path, e.g. /v1/users")

    case .url: String(localized: "URL text, e.g. example.com/api")

    case .contentType: String(localized: "MIME type, e.g. application/json")

    case .requestSize, .responseSize: String(localized: "Size in bytes, e.g. 1024")

    case .duration: String(localized: "Duration in seconds, e.g. 0.5")

    case .requestHeader, .responseHeader, .header:
      rule.operator == .is || rule.operator == .isNot
        ? String(localized: "Header name, e.g. set-cookie, or its whole line, e.g. content-type: application/json")
        : String(localized: "Text in a header line, e.g. content-type: application/json")

    case .requestBody, .responseBody, .body: String(localized: "Text in the body, e.g. error_code")

    case .isWebSocket, .isHTTPS, .isSentByLens, .isDuplicate, .isNPlusOne: ""
    }
  }
}

extension FilterRule {
  static var blank: FilterRule {
    FilterRule(property: .url, operator: .contains)
  }

  var isBlank: Bool {
    validationIssue == .missingValue
  }
}

extension TrafficFilter {
  var editorDraft: TrafficFilter {
    guard rules.isEmpty else { return self }
    var draft = self
    draft.rules = [.blank]
    return draft
  }

  var withoutBlankRules: TrafficFilter {
    var filter = self
    for rule in rules where rule.isBlank {
      filter.removeRule(id: rule.id)
    }
    return filter
  }

  mutating func apply(_ draft: TrafficFilter) {
    rules = draft.withoutBlankRules.rules.map { rule in
      guard !rule.operator.isRegularExpression else { return rule }
      var normalized = rule
      normalized.value = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
      return normalized
    }
    contentTypeFilter = draft.contentTypeFilter
    showOnlyBreakpointed = draft.showOnlyBreakpointed
  }
}

#Preview {
  FilterEditorSheet(filter: .constant(TrafficFilter()))
}
