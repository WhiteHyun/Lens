import AppFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import RequestWindowFeature
import SwiftUI
import TooltipUI
import TransactionDetailUI

struct ResponseHead: View {
  let send: RequestEditor.LastSend
  let transaction: HttpTransaction?
  let outcome: SendOutcome
  let isPaused: Bool
  let requestTab: StoreOf<RequestTab>?

  @Environment(AppState.self) private var appState
  @Environment(TrafficStore.self) private var trafficStore
  @Environment(\.closeResponseDock) private var closeResponseDock
  @State private var loadingID: UUID?
  @State private var unavailableID: UUID?

  private var history: RequestHistory? {
    requestTab?.history
  }

  private var target: RequestHistory.Entry? {
    history.flatMap { $0.isComparing ? $0.baseline : $0.selected }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      if isLine {
        HStack(alignment: .top, spacing: AppLayout.Padding.sm) {
          leadingMenu
          line
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
          actions(offersTraffic: true)
        }
      } else {
        ViewThatFits(in: .horizontal) {
          row(hasCaption: true, offersTraffic: true)
          row(hasCaption: false, offersTraffic: true)
          row(hasCaption: false, offersTraffic: false)
        }
      }
      if let note {
        Text(note)
          .font(.appCaption)
          .foregroundStyle(.secondary)
      }
    }
    .task(id: loadingID) {
      guard let loadingID else { return }
      await openRequest(loadingID)
    }
  }

  private static let rowHeight: CGFloat = 28

  private func row(hasCaption: Bool, offersTraffic: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      leadingMenu
      status
      if hasCaption, let caption {
        Text(verbatim: caption)
          .font(.appCaption)
          .foregroundStyle(.tertiary)
      }
      Spacer(minLength: 0)
      actions(offersTraffic: offersTraffic)
    }
    .lineLimit(1)
    .frame(minHeight: Self.rowHeight)
  }

  private var isLine: Bool {
    send.isLine || outcome == .unavailable
  }

  @ViewBuilder
  private var line: some View {
    if let failure = send.failure {
      Label(failureText(failure), systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(Color.lensTextDanger)
    } else if let cancellation = send.cancellation {
      Label(cancelledLabel(cancellation), systemImage: "xmark.circle")
    } else {
      Text("This result is no longer in Traffic. Send again to see a new response.")
    }
  }

  @ViewBuilder
  private var status: some View {
    if history?.isComparing == true {
      EmptyView()
    } else if isPaused {
      Text("Paused")
        .font(.appCaption)
        .foregroundStyle(.secondary)
    } else if outcome == .sending {
      ProgressView()
        .controlSize(.small)
      Text("Sending…")
        .font(.appCaption)
        .foregroundStyle(.secondary)
    } else if case let .answered(code, time) = outcome {
      StatusBadge(statusCode: code)
      elapsed(time)
    } else if let cancellation = send.cancellation {
      StatusBadge(statusCode: transaction?.statusCode)
      elapsed(cancelledLabel(cancellation))
    }
  }

  private func elapsed(_ text: String) -> some View {
    Text(verbatim: text)
      .font(.appCaption)
      .monospacedDigit()
      .foregroundStyle(.secondary)
  }

  private var caption: String? {
    if let history, history.isComparing {
      let environments = [history.baseline?.environment, history.selected?.environment]
      guard environments[0] != environments[1] else { return nil }
      return environments.map { $0 ?? String(localized: "No Environment") }.joined(separator: " → ")
    }
    guard case .answered = outcome, let transaction, transaction.appliedRules.isEmpty else { return nil }
    return String(localized: "No rules matched")
  }

  private var note: LocalizedStringResource? {
    guard let requestTab else { return nil }
    if let target, target.id == unavailableID {
      return "Some captured bodies are unavailable."
    }
    if requestTab.history.selected?.id != requestTab.history.entries.last?.id {
      return "Viewing a previous send."
    }
    return requestTab.history.changed(since: requestTab.editor) ? "Edited since the last send." : nil
  }

  private func failureText(_ failure: String) -> String {
    guard let transaction, transaction.connectionState == .failed, !transaction.isCancelled else { return failure }
    return catalogText(transaction.failureReason.sentence)
  }

  private func cancelledLabel(_ cancellation: RequestEditor.LastSend.Cancellation) -> String {
    String(localized: "Cancelled after \(cancellation.afterLabel)")
  }

  @ViewBuilder
  private var leadingMenu: some View {
    if let requestTab {
      if requestTab.history.isComparing {
        BaselineMenu(store: requestTab)
      } else if requestTab.history.entries.count > 1 {
        HistoryMenu(store: requestTab)
      }
    }
  }

  private func actions(offersTraffic: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if let requestTab, requestTab.history.canCompare {
        let isComparing = requestTab.history.isComparing
        Button(isComparing ? "Show Response" : "Compare") {
          requestTab.send(.history(.compare(!isComparing)))
        }
        .buttonStyle(.lensQuiet)
        .accessibilityIdentifier("requestCompare")
      }
      if offersTraffic, let transaction {
        Button("Show in Traffic") { appState.showInTraffic(transaction.id) }
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("requestWindowShowInTraffic")
      }
      if target != nil || !offersTraffic {
        moreMenu(offersTraffic: !offersTraffic)
      }
      closeButton
    }
    .fixedSize()
  }

  private func moreMenu(offersTraffic: Bool) -> some View {
    Menu {
      if let requestTab, let target {
        historyItems(of: target, in: requestTab)
      }
      if offersTraffic, let transaction {
        Button("Show in Traffic", systemImage: "arrow.up.forward.square") { appState.showInTraffic(transaction.id) }
      }
    } label: {
      Image(systemName: "ellipsis")
        .accessibilityLabel("More")
    }
    .menuStyle(.button)
    .buttonStyle(.lensQuiet)
    .menuIndicator(.hidden)
    .lensTooltip("More")
    .accessibilityIdentifier("requestResponseMore")
  }

  @ViewBuilder
  private func historyItems(of entry: RequestHistory.Entry, in requestTab: StoreOf<RequestTab>) -> some View {
    let isPinned = requestTab.history.pinnedID == entry.id
    let isAvailable = requestTab.editor.isSending
      ? trafficStore.awaitedTransaction(byId: entry.id) != nil
      : trafficStore.existingTransaction(byId: entry.id) != nil
    Button(isPinned ? "Unpin Baseline" : "Pin as Baseline", systemImage: isPinned ? "pin.slash" : "pin") {
      requestTab.send(.history(.togglePin))
    }
    .disabled(!isPinned && (!isAvailable || entry.result.isUnanswered))
    Button("Open Request in New Tab", systemImage: "plus.square.on.square") {
      unavailableID = nil
      loadingID = entry.id
    }
    .disabled(!isAvailable || requestTab.editor.access == .unavailable || loadingID != nil)
  }

  @ViewBuilder
  private var closeButton: some View {
    if let closeResponseDock {
      Button {
        closeResponseDock()
      } label: {
        Image(systemName: "xmark")
          .accessibilityLabel("Close Response")
      }
      .buttonStyle(.lensQuiet)
      .lensTooltip("Close Response")
      .accessibilityIdentifier("requestCloseResponse")
    }
  }

  private func openRequest(_ id: UUID) async {
    defer { loadingID = nil }
    let space = appState.activeSpaceId
    guard let requestTab, let row = trafficStore.existingTransaction(byId: id) else { return }
    await appState.loadBodies(of: row)
    let window = appState.appStore.collectionsRequest
    guard
      !Task.isCancelled, window.activeTabID == requestTab.id, appState.activeSpaceId == space,
      window.access != .unavailable, window.pendingChange == nil, target?.id == id,
      trafficStore.existingTransaction(byId: id) === row
    else { return }
    guard !row.hasRequestBody || row.requestBody != nil else {
      unavailableID = id
      return
    }
    appState.appStore.send(.collectionsRequest(.duplicate(
      RepeatableRequest(from: row),
      destination: requestTab.editor.saveLocationID,
    )))
  }
}

private struct HistoryMenu: View {
  @Bindable var store: StoreOf<RequestTab>
  @Environment(TrafficStore.self) private var trafficStore

  var body: some View {
    let history = store.history
    Menu {
      Picker("History", selection: $store.history.selectedEntryID.sending(\.history.inspect)) {
        ForEach(history.entries.reversed()) { entry in
          Group {
            if entry.id == history.pinnedID {
              Label(title(of: entry), systemImage: "pin.fill")
            } else {
              Text(verbatim: title(of: entry))
            }
          }
          .tag(Optional(entry.id))
        }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    } label: {
      MenuTitle(text: history.selected.map { "#\($0.number)" } ?? "")
        .accessibilityLabel("History")
        .accessibilityValue(history.selected.map(title) ?? "")
    }
    .menuStyle(.button)
    .buttonStyle(.lensQuiet)
    .menuIndicator(.hidden)
    .fixedSize()
    .lensTooltip("History")
    .accessibilityIdentifier("requestHistory")
  }

  private func title(of entry: RequestHistory.Entry) -> String {
    let outcome = SendOutcome(
      entry.result,
      row: trafficStore.existingTransaction(byId: entry.id),
      isSending: store.editor.isSending && entry.id == store.history.entries.last?.id,
    )
    return "#\(entry.number) · \(outcome.text) · \(entry.environment ?? String(localized: "No Environment"))"
  }
}

private struct BaselineMenu: View {
  let store: StoreOf<RequestTab>

  var body: some View {
    let history = store.history
    if let base = history.baseline, let latest = history.selected {
      Menu {
        Button("Previous Send") { store.send(.history(.pin(nil))) }
        Divider()
        ForEach(history.baselines.reversed()) { entry in
          Button { store.send(.history(.pin(entry.id))) } label: {
            Label(title(of: entry), systemImage: entry.id == history.pinnedID ? "pin.fill" : "pin")
          }
        }
      } label: {
        MenuTitle(text: "#\(base.number) → #\(latest.number)")
      }
      .menuStyle(.button)
      .buttonStyle(.lensQuiet)
      .menuIndicator(.hidden)
      .fixedSize()
      .lensTooltip("Choose Baseline")
      .accessibilityIdentifier("requestComparison-\(base.number)-\(latest.number)")
    }
  }

  private func title(of entry: RequestHistory.Entry) -> String {
    "#\(entry.number) · \(entry.environment ?? String(localized: "No Environment"))"
  }
}

private struct MenuTitle: View {
  let text: String

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Text(verbatim: text)
        .monospacedDigit()
      Image(systemName: "chevron.up.chevron.down")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
  }
}
