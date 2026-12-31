import ButtonsUI
import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TooltipUI

public nonisolated struct RuleWhenDevices: Equatable, Sendable {
  public var ids: Set<TrafficClientID>
  public var title: String

  public init(ids: Set<TrafficClientID>, title: String) {
    self.ids = ids
    self.title = title
  }
}

public struct RuleWhenSection<Fields: View>: View {
  private let matcher: RuleMatchTest
  private let devices: RuleWhenDevices?
  private let source: RuleSourceRequest?
  private let needsPattern: Bool
  private let spacing: CGFloat
  @Binding private var isExpanded: Bool
  private let fields: Fields

  public init(
    matcher: RuleMatchTest,
    devices: RuleWhenDevices? = nil,
    source: RuleSourceRequest?,
    needsPattern: Bool = false,
    spacing: CGFloat = AppLayout.Padding.sm,
    isExpanded: Binding<Bool>,
    @ViewBuilder fields: () -> Fields,
  ) {
    self.matcher = matcher
    self.devices = devices
    self.source = source
    self.needsPattern = needsPattern
    self.spacing = spacing
    _isExpanded = isExpanded
    self.fields = fields()
  }

  private var showsFields: Bool {
    source == nil || isExpanded
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: spacing) {
      if let source {
        RuleWhenLine(
          matcher: matcher,
          devices: devices,
          source: source,
          needsPattern: needsPattern,
          isExpanded: $isExpanded,
        )
      } else {
        WhenTitle()
      }
      if showsFields {
        fields
      }
      UninspectedHostNotice(matcher: matcher)
      if showsFields {
        RuleMatchingRequestsView(
          condition: .init(matcher: matcher, devices: devices?.ids),
          request: source?.request,
          needsPattern: needsPattern,
        )
      }
    }
  }
}

private struct WhenTitle: View {
  var body: some View {
    Text("When")
      .font(.appBody.weight(.semibold))
      .foregroundStyle(.secondary)
  }
}

private struct RuleWhenLine: View {
  let matcher: RuleMatchTest
  let devices: RuleWhenDevices?
  let source: RuleSourceRequest
  let needsPattern: Bool
  @Binding var isExpanded: Bool

  private var isOnlyMatch: Bool {
    source.isOnlyMatch(of: matcher) && devices?.ids.contains(source.request.sender) ?? true
  }

  private var address: String {
    guard !isOnlyMatch else { return source.request.address }
    let pattern = matcher.pattern ?? ""
    return pattern.isEmpty && !needsPattern ? String(localized: "Any URL") : pattern
  }

  private var spokenLabel: String {
    var parts = [String(localized: "When"), matcher.method?.uppercased() ?? "", address, devices?.title ?? ""]
    if isOnlyMatch {
      parts.append(String(localized: "This request only"))
    }
    return parts.filter { !$0.isEmpty }.joined(separator: ", ")
  }

  var body: some View {
    RuleDisclosureButton(isExpanded: $isExpanded) {
      HStack(spacing: AppLayout.Padding.sm) {
        WhenTitle()
        if let method = matcher.method, !method.isEmpty {
          MethodBadge(method: method.uppercased())
            .fixedSize()
        }
        Text(verbatim: address)
          .font(.appMonoSmall)
          .lineLimit(1)
          .truncationMode(.middle)
          .lensTooltip(verbatim: address)
          .accessibilityHidden(true)
        Spacer(minLength: 0)
        if let devices {
          Text(verbatim: devices.title)
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
        }
        if isOnlyMatch {
          Text("This request only")
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .fixedSize()
        }
      }
    }
    .accessibilityLabel(Text(verbatim: spokenLabel))
    .accessibilityIdentifier("rule-when-toggle")
  }
}

private struct UninspectedHostNotice: View {
  let matcher: RuleMatchTest
  @Environment(\.inspectedHosts) private var inspectedHosts

  private var uninspectedHost: String? {
    guard
      let pattern = matcher.pattern,
      let host = InspectedHosts.host(namedBy: pattern, mode: matcher.mode),
      !inspectedHosts.contains(host)
    else { return nil }
    return host
  }

  var body: some View {
    if let host = uninspectedHost {
      HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
        Label(
          "Lens doesn't inspect \(host), so this rule won't apply to its traffic.",
          systemImage: "exclamationmark.triangle",
        )
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: AppLayout.Padding.sm)
        Button("Inspect Host") { inspectedHosts.add(host) }
          .buttonStyle(.lensQuiet)
          .allowsWindowActivationEvents(false)
          .accessibilityIdentifier("rule-inspect-host")
      }
    }
  }
}
