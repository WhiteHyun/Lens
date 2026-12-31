import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TooltipUI

struct RuleMatchingRequestsView: View {
  let condition: Condition
  let request: RuleRequest?
  let needsPattern: Bool

  nonisolated struct Condition: Equatable {
    var matcher: RuleMatchTest
    var devices: Set<TrafficClientID>?
  }

  nonisolated struct CheckedAddress: Equatable {
    var url = ""
    var method = "GET"
  }

  @Environment(TrafficStore.self) private var trafficStore: TrafficStore?
  @State private var isExpanded = false
  @State private var preview: RuleMatchPreview?
  @State private var checked: CheckedAddress = .init()
  @State private var filled: CheckedAddress = .init()

  private var matcher: RuleMatchTest {
    condition.matcher
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      RuleDisclosureButton(isExpanded: $isExpanded) {
        Text("Matching requests")
          .font(.appBody.weight(.medium))
        if let count = preview?.totalCount {
          Text(count, format: .number)
            .font(.appCaption)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
        }
        Spacer(minLength: 0)
      }
      .accessibilityLabel(Text(verbatim: toggleLabel))
      .accessibilityIdentifier("rule-test-toggle")

      if isExpanded {
        VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
          recentMatches
          addressFields
          if let result {
            resultView(result)
          }
        }
        .padding(.leading, AppLayout.Padding.md + AppLayout.Padding.xs)
      }
    }
    .task(id: condition) { await conditionChanged() }
    .onChange(of: isExpanded) { fillAddress() }
  }

  private var toggleLabel: String {
    let title = String(localized: "Matching requests")
    return preview.map { "\(title), \($0.totalCount)" } ?? title
  }

  private var isPatternMissing: Bool {
    needsPattern && matcher.pattern?.isEmpty != false
  }

  private func conditionChanged() async {
    try? await Task.sleep(for: .milliseconds(150))
    guard !Task.isCancelled else { return }
    let store = trafficStore
    for await _ in Observations({ store?.listVersion }) {
      await countMatches()
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
    }
  }

  private func countMatches() async {
    guard !isPatternMissing else {
      preview = nil
      return
    }
    let candidates = RuleMatchPreview.candidates(from: trafficStore?.transactions ?? [])
    let counted = await RuleMatchPreview.evaluate(matcher, sentBy: condition.devices, among: candidates)
    guard !Task.isCancelled else { return }
    preview = counted
    if filled.url.isEmpty {
      fillAddress()
    }
  }

  @ViewBuilder
  private var recentMatches: some View {
    if let emptyText {
      emptyText
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    } else if let preview {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(preview.recentMatches) { RuleMatchRow(request: $0) }
      }
    }
  }

  private var emptyText: Text? {
    if isPatternMissing {
      Text("Enter a URL pattern to preview matching traffic.")
    } else if preview?.totalCount == 0 {
      Text("No current traffic matches this rule.")
    } else {
      nil
    }
  }

  private func fillAddress() {
    guard isExpanded, checked == filled, let start = request ?? preview?.recentMatches.first else { return }
    filled = CheckedAddress(url: start.url.absoluteString, method: start.method.uppercased())
    checked = filled
  }

  private var result: RuleMatchTestResult? {
    guard !isPatternMissing else { return nil }
    guard matcher.isPatternValid else { return .invalidPattern }
    guard !checked.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return matcher.evaluate(url: checked.url, method: checked.method)
  }

  private var addressFields: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppLayout.Padding.sm) {
        methodPicker
        urlField.frame(minWidth: 220)
      }
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        urlField
        methodPicker
      }
    }
  }

  private var urlField: some View {
    TextField("Test URL", text: $checked.url, prompt: Text("https://api.example.com/users"))
      .textFieldStyle(.roundedBorder)
      .font(.appMonoSmall)
      .accessibilityLabel("Test URL")
      .accessibilityIdentifier("rule-test-url")
      .onSubmit {
      }
  }

  private var methodPicker: some View {
    Picker("Test method", selection: $checked.method) {
      ForEach(methods, id: \.self) { Text($0).tag($0) }
    }
    .labelsHidden()
    .frame(width: 104)
    .accessibilityLabel("Test method")
    .accessibilityIdentifier("rule-test-method")
  }

  private var methods: [String] {
    let known = ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS", "CONNECT", "TRACE"]
    return known.contains(checked.method) ? known : known + [checked.method]
  }

  private func resultView(_ result: RuleMatchTestResult) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      Label(result.title, systemImage: result == .matched ? "checkmark.circle.fill" : "info.circle")
        .font(.appBody.weight(.semibold))
        .foregroundStyle(result == .matched ? Color.green : Color.primary)
        .accessibilityIdentifier("rule-test-result")
      Text(result.detail)
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct RuleMatchRow: View {
  let request: RuleRequest

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      MethodBadge(method: request.method)
        .fixedSize()
        .frame(width: 60, alignment: .leading)
      Text(verbatim: request.address)
        .font(.appMonoSmall)
        .lineLimit(1)
        .truncationMode(.middle)
        .lensTooltip(verbatim: request.address)
      Spacer(minLength: 0)
    }
    .frame(minHeight: 24)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: "\(request.method) \(request.address)"))
  }
}
