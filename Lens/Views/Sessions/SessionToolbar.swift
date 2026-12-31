import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import ProxyEngine
import SearchFieldUI
import SessionsFeature
import SwiftUI
import TooltipUI
import TrafficFeature
import WorkspaceChromeUI

struct SessionToolbar: View {
  let store: StoreOf<SessionsFeature>
  let run: CaptureRunSummary
  let rules: CapturedRuleSet?
  @Bindable var reading: SessionReading
  @State private var showsRules = false
  @State private var showsNotes = false

  var body: some View {
    PageToolbarLayout(spacing: AppLayout.Padding.sm, rowSpacing: AppLayout.Padding.xs) {
      LensSearchField(
        placeholder: "Search URL or host",
        text: $reading.filter.searchText,
        idealWidth: 180,
        maxWidth: .infinity,
      )
      .pageSearch(.sessions, text: $reading.filter.searchText)
      TrafficScopeChips(filter: $reading.filter)
      HStack(spacing: AppLayout.Padding.xs) {
        rulesButton
        notesButton
        moreMenu
      }
      .fixedSize()
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
  }

  @ViewBuilder
  private var rulesButton: some View {
    if let rules, !rules.isEmpty {
      let count = rules.rewriteRules.count + rules.mapLocalRules.count + rules.breakpointRules.count
      Button { showsRules.toggle() } label: {
        label(Text("Rules \(count)"), systemImage: "slider.horizontal.3")
      }
      .buttonStyle(.plain)
      .lensTooltip("Rules active in this run")
      .popover(isPresented: $showsRules, arrowEdge: .bottom) { SessionRulesList(rules: rules) }
      .accessibilityIdentifier("sessionRules")
    }
  }

  @ViewBuilder
  private var notesButton: some View {
    if let notes = run.notes, !notes.isEmpty {
      Button { showsNotes.toggle() } label: {
        label(Text("Notes"), systemImage: "note.text")
      }
      .buttonStyle(.plain)
      .popover(isPresented: $showsNotes, arrowEdge: .bottom) {
        SessionPopover {
          Text(verbatim: notes)
            .font(.appBody)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .accessibilityIdentifier("sessionNotes")
    }
  }

  private var moreMenu: some View {
    Menu {
      SessionActions(store: store, run: run, isOpened: true)
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .lensTooltip("More actions")
    .accessibilityLabel("More actions for \(run.name)")
    .accessibilityIdentifier("sessionMore")
  }

  private func label(_ title: Text, systemImage: String) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: systemImage)
      title
        .monospacedDigit()
    }
    .font(.appCaption.weight(.medium))
    .foregroundStyle(.secondary)
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: 28)
    .contentShape(Rectangle())
    .hoverHighlight()
  }
}

private struct SessionPopover<Content: View>: View {
  @ViewBuilder let content: Content
  @State private var height: CGFloat = 0

  private static var maxHeight: CGFloat {
    360
  }

  var body: some View {
    ScrollView {
      content
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppLayout.Padding.lg)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(width: 340, height: min(max(height, 1), Self.maxHeight))
  }
}

private struct SessionRulesList: View {
  let rules: CapturedRuleSet

  var body: some View {
    SessionPopover {
      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        Text("Rules active in this run")
          .font(.appHeadline)
        group(.rewrite, rules.rewriteRules.map { Entry(name: $0.name, pattern: $0.matchPattern) })
        group(.mapLocal, rules.mapLocalRules.map { Entry(name: $0.name, pattern: $0.matchPattern) })
        group(.breakpoint, rules.breakpointRules.map { Entry(name: $0.name, pattern: $0.matchPattern) })
      }
    }
  }

  private struct Entry {
    let name: String
    let pattern: String?
  }

  @ViewBuilder
  private func group(_ kind: AppliedRule.Kind, _ entries: [Entry]) -> some View {
    if !entries.isEmpty {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        HStack(spacing: AppLayout.Padding.xs) {
          Image(systemName: kind.glyph)
            .foregroundStyle(kind.tint)
          Text(verbatim: kind.label)
            .foregroundStyle(.secondary)
        }
        .font(.appCaption.weight(.semibold))
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
          VStack(alignment: .leading, spacing: 0) {
            (entry.name.isEmpty ? Text("(unnamed)") : Text(verbatim: entry.name))
              .font(.appBody)
            if let pattern = entry.pattern, !pattern.isEmpty {
              Text(verbatim: pattern)
                .font(.appMonoSmall)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
            }
          }
          .lineLimit(1)
          .textSelection(.enabled)
        }
      }
    }
  }
}
