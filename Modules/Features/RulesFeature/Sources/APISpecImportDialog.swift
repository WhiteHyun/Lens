import AlertUI
import APISpecKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TooltipUI

struct APISpecImportDialog: View {
  @Bindable var store: StoreOf<APISpecImportFeature>
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
        .padding(.top, 26)
        .padding(.horizontal, 24)
        .padding(.bottom, 14)

      if !store.spec.servers.isEmpty {
        servers
          .padding(.horizontal, 24)
          .padding(.bottom, 14)
      }

      hairline
      scenarioList
      hairline
      footer
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
    .lensDialogPanel(width: 720)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Import API Spec")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(ink())
      Text(verbatim: subtitle)
        .font(.system(size: 13))
        .foregroundStyle(ink(0.6))
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.top, 6)

      HStack(spacing: 12) {
        ForEach(changeCounts, id: \.change) { item in
          HStack(spacing: 4) {
            Text(item.count, format: .number)
              .monospacedDigit()
              .foregroundStyle(ink(0.85))
            Text(item.change.label)
              .foregroundStyle(ink(0.55))
          }
        }
        Spacer(minLength: 8)
        if store.selectableCount > 0 {
          Button("Select All") { store.send(.selectAllTapped) }
            .buttonStyle(.link)
            .allowsWindowActivationEvents(false)
            .disabled(store.tickedCount == store.selectableCount)
          Button("Select None") { store.send(.selectNoneTapped) }
            .buttonStyle(.link)
            .allowsWindowActivationEvents(false)
            .disabled(store.tickedCount == 0)
        }
      }
      .font(.system(size: 12))
      .padding(.top, 14)
    }
  }

  private var subtitle: String {
    let operations = store.plan.groups.count { $0.isInSpec }
    let scenarios = store.spec.scenarioCount
    let counts = [
      operations == 1 ? String(localized: "1 operation") : String(localized: "\(String(operations)) operations"),
      scenarios == 1 ? String(localized: "1 scenario") : String(localized: "\(String(scenarios)) scenarios"),
    ].joined(separator: " · ")
    let version = store.spec.version.map { $0.first?.isNumber == true && $0.contains(".") ? "v\($0)" : $0 }
    return [store.spec.title, version, counts]
      .compactMap(\.self)
      .joined(separator: " · ")
  }

  private var changeCounts: [(change: APISpecImportPlan.Change, count: Int)] {
    [APISpecImportPlan.Change.new, .updated, .edited, .removed, .unchanged]
      .map { ($0, store.plan.count($0)) }
      .filter { $0.count > 0 }
  }

  private var servers: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Apply to")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(ink(0.55))
      ForEach(store.spec.servers) { server in
        Toggle(isOn: $store[isServerOn: server.url]) {
          HStack(spacing: 6) {
            Text(verbatim: server.url)
              .font(.appMono)
              .foregroundStyle(ink(0.85))
              .lineLimit(1)
              .truncationMode(.middle)
            if let note = server.note {
              Text(verbatim: note)
                .font(.system(size: 12))
                .foregroundStyle(ink(0.5))
                .lineLimit(1)
            }
            if !store.state.isInspected(server) {
              Text("Not inspected")
                .font(.appBadge)
                .foregroundStyle(.orange)
            }
          }
        }
        .toggleStyle(.lensCheckbox)
      }

      if store.needsServer {
        Label("Choose at least one server.", systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12))
          .foregroundStyle(.orange)
      } else if !store.uninspectedHosts.isEmpty {
        inspectHosts
      }
    }
  }

  @ViewBuilder
  private var inspectHosts: some View {
    let hosts = store.uninspectedHosts
    VStack(alignment: .leading, spacing: 2) {
      Toggle(isOn: $store.addsInspectedHosts) {
        Text(hosts.count == 1
          ? "Also inspect \(hosts[0])"
          : "Also inspect \(String(hosts.count)) hosts: \(hosts.formatted(.list(type: .and)))")
          .font(.system(size: 12))
          .foregroundStyle(ink(0.85))
          .lineLimit(2)
      }
      .toggleStyle(.lensCheckbox)
      Text(store.isInspectionEnabled
        ? "Map Local only answers hosts Lens inspects."
        : "HTTPS inspection is off, so these rules won't answer HTTPS requests until it is on.")
        .font(.system(size: 11))
        .foregroundStyle(ink(0.5))
        .padding(.leading, 20)
    }
    .padding(.top, 4)
  }

  private var scenarioList: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(store.plan.groups) { group in
          groupRow(group)
          if !store.collapsedGroups.contains(group.id) {
            ForEach(group.rows) { row in
              scenarioRow(row)
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
    .frame(minHeight: 72, maxHeight: 420)
  }

  private func groupRow(_ group: APISpecImportPlan.Group) -> some View {
    let isCollapsed = store.collapsedGroups.contains(group.id)
    let ticked = store.state.tickedCount(inGroup: group.id)
    return HStack(spacing: 8) {
      Button { store.send(.groupDisclosureTapped(group.id)) } label: {
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(ink(0.5))
          .rotationEffect(.degrees(isCollapsed ? 0 : 90))
          .frame(width: 16, height: 16)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(isCollapsed ? "Show scenarios" : "Hide scenarios")

      Toggle("Import \(group.title)", isOn: $store[isGroupOn: group.id])
        .toggleStyle(.lensCheckbox)
        .labelsHidden()
        .disabled(ticked.total == 0)

      MethodBadge(method: group.method)
        .fixedSize()
      Text(verbatim: group.path)
        .font(.appMono)
        .foregroundStyle(ink(group.isInSpec ? 0.9 : 0.5))
        .lineLimit(1)
        .truncationMode(.middle)
        .layoutPriority(1)
      if let summary = group.summary {
        Text(verbatim: summary)
          .font(.system(size: 12))
          .foregroundStyle(ink(0.5))
          .lineLimit(1)
      } else if !group.isInSpec {
        Text("No longer in the spec")
          .font(.system(size: 12))
          .foregroundStyle(ink(0.5))
      }
      Spacer(minLength: 8)
      if ticked.total > 0 {
        Text("\(ticked.ticked) of \(ticked.total)")
          .font(.system(size: 11))
          .monospacedDigit()
          .foregroundStyle(ink(0.5))
          .fixedSize()
      } else {
        Text("Unchanged")
          .font(.system(size: 11))
          .foregroundStyle(ink(0.4))
          .fixedSize()
      }
    }
    .frame(minHeight: 30)
    .padding(.top, 4)
  }

  private func scenarioRow(_ row: APISpecImportPlan.Row) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Toggle("Import \(row.label)", isOn: $store[isRowOn: row.id])
        .toggleStyle(.lensCheckbox)
        .labelsHidden()
        .disabled(!row.isSelectable)

      statusCode(row)
        .frame(width: 44, alignment: .leading)

      VStack(alignment: .leading, spacing: 1) {
        if let name = row.exampleName {
          Text(verbatim: name)
            .font(.appMonoSmall)
            .foregroundStyle(ink(row.change == .unchanged ? 0.45 : 0.85))
            .lineLimit(1)
          if let summary = row.summary {
            Text(verbatim: summary)
              .font(.system(size: 12))
              .foregroundStyle(ink(0.5))
              .lineLimit(1)
          }
        } else {
          Text(verbatim: row.summary ?? row.label)
            .font(.system(size: 12))
            .foregroundStyle(ink(row.change == .unchanged ? 0.45 : 0.7))
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      changeTag(row.change)
    }
    .padding(.leading, 48)
    .padding(.vertical, 3)
    .lensTooltip(verbatim: row.existing?.name ?? row.rule?.name ?? row.label)
  }

  @ViewBuilder
  private func statusCode(_ row: APISpecImportPlan.Row) -> some View {
    let text = Text(verbatim: String(row.statusCode))
      .font(.appMonoSmall.weight(.medium))
      .foregroundStyle(Color.forStatusCode(row.statusCode))
    if row.isStatusAssumed {
      HStack(spacing: 1) {
        text
        Text(verbatim: "*")
          .font(.appMonoSmall)
          .foregroundStyle(ink(0.5))
      }
      .lensTooltip("The spec gives no status code here. The rule answers \(String(row.statusCode)); change it in the rule.")
    } else {
      text
    }
  }

  private func changeTag(_ change: APISpecImportPlan.Change) -> some View {
    Text(change.label)
      .font(.appBadge)
      .foregroundStyle(change.tint(ink: ink))
      .fixedSize()
      .lensTooltip(change.explanation)
  }

  private var footer: some View {
    HStack(spacing: 8) {
      if let failure = store.failure {
        Label(failure, systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12))
          .foregroundStyle(Color.lensTextDanger)
          .lineLimit(2)
      } else if store.tickedCount == 0, store.schemaOnlyCount > 0 {
        Text("Import keeps the spec's types and descriptions with rules already here, for their models: \(store.schemaOnlyCount)")
          .font(.system(size: 12))
          .foregroundStyle(ink(0.5))
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("apiSpecImportSchemaNote")
      } else {
        Text("Rules are added switched off. Switching one scenario on switches the others for that request off.")
          .font(.system(size: 12))
          .foregroundStyle(ink(0.5))
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      Button("Cancel") { store.send(.cancelTapped) }
        .lensDialogButton(role: .secondary, shortcut: .cancel)
        .disabled(store.isApplying)
      Button { store.send(.importTapped) } label: { importLabel }
        .lensDialogButton(role: .primary, shortcut: .return)
        .disabled(!store.canImport && !store.isApplying)
        .allowsHitTesting(!store.isApplying)
        .accessibilityIdentifier("apiSpecImportButton")
    }
  }

  @ViewBuilder
  private var importLabel: some View {
    if store.isApplying {
      HStack(spacing: 6) {
        ImportProgressRing(fraction: store.progress?.fraction ?? 0)
        if let progress = store.progress, progress.total > 0 {
          Text("Importing \(progress.done) of \(progress.total)")
            .monospacedDigit()
        } else {
          Text("Importing…")
        }
      }
    } else {
      Text(importTitle)
    }
  }

  private var importTitle: LocalizedStringKey {
    let count = store.tickedCount
    return count == 0 ? "Import" : "Import \(count)"
  }

  private var hairline: some View {
    Rectangle()
      .fill(ink(0.08))
      .frame(height: 1)
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}

extension APISpecImportPlan.Change {
  fileprivate var label: LocalizedStringResource {
    switch self {
    case .new: LocalizedStringResource("apiSpec.change.new", defaultValue: "New")
    case .updated: "Updated"
    case .edited: "Edited"
    case .unchanged: "Unchanged"
    case .removed: "Removed"
    }
  }

  fileprivate var explanation: LocalizedStringResource {
    switch self {
    case .new: "Importing adds this rule, switched off."
    case .updated: "The spec changed this response. Importing updates the rule."
    case .edited: "This rule differs from the spec. Importing replaces it with the spec's response."
    case .unchanged: "The rule already matches the spec."
    case .removed: "The spec no longer has this response. Importing deletes the rule."
    }
  }

  @MainActor
  fileprivate func tint(ink: (Double) -> Color) -> Color {
    switch self {
    case .new,
         .updated: ink(0.6)
    case .edited: .orange
    case .unchanged: ink(0.35)
    case .removed: .lensTextDanger
    }
  }
}

extension APISpecImportPlan.Row {
  fileprivate var exampleName: String? {
    let parts = label.split(separator: " ", maxSplits: 1)
    let status = parts.first.map(String.init) ?? ""
    let isStatus = Int(status) != nil || status == "default" || status.hasSuffix("XX")
    guard isStatus else { return label }
    return parts.count == 2 ? String(parts[1]) : nil
  }
}

private struct ImportProgressRing: View {
  let fraction: Double

  var body: some View {
    ZStack {
      Circle().stroke(.foreground.opacity(0.25), lineWidth: 2)
      Circle()
        .trim(from: 0, to: max(fraction, 0.02))
        .stroke(.foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 0.15), value: fraction)
    }
    .frame(width: 12, height: 12)
    .accessibilityHidden(true)
  }
}
