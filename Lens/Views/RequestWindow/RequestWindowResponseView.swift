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
import TrafficFeature
import TransactionDetailUI

struct RequestWindowResponseView: View {
  let latest: RequestEditor.LastSend
  let requestTab: StoreOf<RequestTab>?
  private var lastSend: RequestEditor.LastSend {
    requestTab?.history.selected?.result ?? latest
  }

  init(lastSend: RequestEditor.LastSend, requestTab: StoreOf<RequestTab>? = nil) {
    latest = lastSend
    self.requestTab = requestTab
  }

  @Environment(AppState.self) private var appState
  @Environment(TrafficStore.self) private var trafficStore
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @State private var tab: DetailTabChoice = .init()
  @State private var sections: DetailSections = .init()
  @State private var sheets: DetailSheets = .init()
  @State private var bodyReadingPlaces: BodyReadingPlaces = .init()
  @Environment(\.showSaveFromResponse) private var showSaveFromResponse
  @Environment(\.showsResponseSummary) private var showsSummary
  @Environment(\.isRequestInView) private var isInView

  var body: some View {
    if showsSummary {
      summary
    } else {
      full
    }
  }

  private var isSending: Bool {
    guard let requestTab else { return true }
    return requestTab.editor.isSending && lastSend.transactionID == latest.transactionID
  }

  private var summary: some View {
    let row = trafficStore.awaitedTransaction(byId: lastSend.transactionID)
    return HStack(spacing: AppLayout.Padding.xs) {
      switch SendOutcome(lastSend, row: row, isSending: isSending) {
      case let .answered(code, time):
        StatusBadge(statusCode: code)
        Text(verbatim: time)
          .monospacedDigit()
          .foregroundStyle(.secondary)

      case let .cancelled(code):
        if let code {
          StatusBadge(statusCode: code)
        }
        Text("Cancelled").foregroundStyle(.secondary)

      case .failed:
        Label("Failed", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(Color.lensTextDanger)

      case .sending: Text("Sending…").foregroundStyle(.secondary)

      case .unavailable: Text("Unavailable").foregroundStyle(.secondary)
      }
      Image(systemName: "chevron.up")
        .font(.appCaption.weight(.semibold))
        .foregroundStyle(.tertiary)
    }
    .font(.appCaption)
    .contentShape(Rectangle())
  }

  private var full: some View {
    let transaction = trafficStore.awaitedTransaction(byId: lastSend.transactionID)
    let interception = transaction.flatMap(interception)
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        ResponseHead(
          send: lastSend,
          transaction: transaction,
          outcome: SendOutcome(lastSend, row: transaction, isSending: isSending),
          isPaused: interception != nil,
          requestTab: requestTab,
        )
        if let transaction, !lastSend.isLine {
          refreshLine
          ruleChips(transaction.appliedRules)
          captureChips
        }
      }
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.vertical, AppLayout.Padding.sm)
      if let transaction, !lastSend.isLine {
        Divider()
        response(transaction, pausedAt: interception)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .detailSheets($sheets, store: appState.appStore.scope(state: \.traffic, action: \.traffic))
  }

  @ViewBuilder
  private func response(_ transaction: HttpTransaction, pausedAt interception: BreakpointInterception?) -> some View {
    if let interception {
      paused(at: interception)
    } else if let requestTab, requestTab.history.isComparing, let base = requestTab.history.baseline {
      if requestTab.editor.isSending {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let original = trafficStore.existingTransaction(byId: base.id) {
        ResponseComparison(baseline: original, latest: transaction, store: requestTab)
      } else {
        Text("The baseline is no longer in Traffic.").font(.appCaption).padding(AppLayout.Padding.md)
      }
    } else {
      TransactionDetailContent(
        transaction: transaction,
        store: appState.appStore.scope(state: \.traffic, action: \.traffic),
        tab: Binding(
          get: {
            var choice = tab
            if let pane = requestTab.flatMap({ DetailTab(rawValue: $0.history.pane) }) {
              choice.tab = pane
            }
            return choice
          },
          set: { choice in
            tab = choice
            requestTab?.send(.history(.pane(choice.tab.rawValue)))
          },
        ),
        sections: $sections,
        sheets: $sheets,
        showsIdentityBar: false,
      )
      .environment(\.bodyReadingPlaces, bodyReadingPlaces)
      .environment(\.isBodyInView, isInView)
    }
  }

  @ViewBuilder
  private func ruleChips(_ rules: [AppliedRule]) -> some View {
    if !rules.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: AppLayout.Padding.xs) {
          ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
            Button {
              appState.showRule(rule.ruleID)
            } label: {
              Label(rule.ruleName.isEmpty ? rule.kind.label : rule.ruleName, systemImage: rule.kind.glyph)
                .font(.appCaption)
                .foregroundStyle(rule.kind.tint)
                .padding(.horizontal, AppLayout.Padding.sm)
                .padding(.vertical, 2)
                .background(rule.kind.tint.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .lensTooltip("\(rule.kind.label) · \(phaseLabel(rule.phase)) — show in Rules")
          }
        }
      }
    }
  }

  @ViewBuilder
  private var refreshLine: some View {
    if let refresh = lastSend.refresh {
      HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
        Label {
          refreshText(refresh)
        } icon: {
          Image(systemName: refresh.outcome == .resent ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
        }
        .font(.appCaption)
        .foregroundStyle(refreshTint(refresh.outcome))
        .fixedSize(horizontal: false, vertical: true)
        if refresh.outcome == .resent {
          Button("Show the 401") { appState.showInTraffic(refresh.firstTransactionID) }
            .buttonStyle(.plain)
            .font(.appCaption)
            .foregroundStyle(.tint)
            .accessibilityIdentifier("requestWindowShowUnauthorized")
        }
      }
      .accessibilityIdentifier("requestWindowRefresh")
    }
  }

  private func refreshText(_ refresh: RefreshReport) -> Text {
    let name = refresh.requestName
    if refresh.requestID == nil {
      return tokenText(refresh)
    }
    if let login = refresh.login {
      return loginText(refresh.outcome, refresh: name, login: login.requestName)
    }
    return switch refresh.outcome {
    case .resent:
      refresh.refreshTransactionID == nil
        ? Text("Got a 401. \(name) had just refreshed, so the request was sent again.")
        : Text("Got a 401, sent \(name), then sent the request again.")

    case .unchanged:
      Text("Got a 401 and sent \(name), but nothing this request uses changed, so it wasn’t sent again.")

    case .notAllowed:
      Text("Got a 401, but \(name) wasn’t allowed to be sent.")

    case .missing:
      Text("Got a 401, but the refresh request \(name) is no longer in this Space.")

    case let .failed(message):
      Text("Got a 401, but \(name) couldn’t refresh: \(message)")
    }
  }

  private func tokenText(_ refresh: RefreshReport) -> Text {
    switch refresh.outcome {
    case .resent:
      refresh.refreshTransactionID == nil
        ? Text("Got a 401. Lens had just got a new token, so the request was sent again.")
        : Text("Got a 401, got a new token, then sent the request again.")

    case .unchanged:
      Text("Got a 401 and a new token, but nothing this request uses changed, so it wasn’t sent again.")

    case .notAllowed, .missing:
      Text("Got a 401, but the token request wasn’t allowed to be sent.")

    case let .failed(message):
      Text("Got a 401, but Lens couldn’t get a new token: \(message)")
    }
  }

  private func loginText(_ outcome: RefreshReport.Outcome, refresh: String, login: String) -> Text {
    switch outcome {
    case .resent:
      Text("Got a 401. \(refresh) brought no new value, so Lens sent \(login), then sent the request again.")

    case .unchanged:
      Text("Got a 401, sent \(refresh) and \(login), but nothing this request uses changed, so it wasn’t sent again.")

    case .notAllowed:
      Text("Got a 401. \(refresh) brought no new value, and \(login) wasn’t allowed to be sent.")

    case .missing:
      Text("Got a 401. \(refresh) brought no new value, and \(login) is no longer in this Space.")

    case let .failed(message):
      Text("Got a 401. \(refresh) brought no new value, and \(login) didn’t go through: \(message)")
    }
  }

  private func refreshTint(_ outcome: RefreshReport.Outcome) -> Color {
    switch outcome {
    case .resent: .secondary
    case .unchanged, .notAllowed: .lensTextWarning
    case .missing, .failed: .lensTextDanger
    }
  }

  @ViewBuilder
  private var captureChips: some View {
    if !lastSend.captureResults.isEmpty || lastSend.captureFailure != nil {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: AppLayout.Padding.sm) {
          ForEach(Array(lastSend.captureResults.enumerated()), id: \.offset) { _, result in
            Button { showSaveFromResponse() } label: {
              Label {
                Text(verbatim: result.variable).font(.appMonoSmall)
              } icon: {
                Image(systemName: result.found ? "checkmark.circle.fill" : "questionmark.circle")
              }
              .font(.appCaption)
              .foregroundStyle(result.found ? Color.lensTextSuccess : Color.lensTextWarning)
            }
            .buttonStyle(.plain)
            .lensTooltip(captureTooltip(result))
            .accessibilityIdentifier("requestWindowCapture")
          }
          if let failure = lastSend.captureFailure {
            Text("Couldn’t save variables: \(failure)")
              .font(.appCaption)
              .foregroundStyle(Color.lensTextDanger)
              .lineLimit(1)
          }
        }
      }
    }
  }

  private func captureTooltip(_ result: CaptureResult) -> LocalizedStringResource {
    guard result.found else { return "Not found in this response; the variable keeps its value" }
    guard let environment = lastSend.captureEnvironment else { return "Saved to All Environments" }
    return "Saved to \(environment)"
  }

  private func phaseLabel(_ phase: AppliedRule.Phase) -> String {
    phase == .request ? String(localized: "Request") : String(localized: "Response")
  }

  private func paused(at interception: BreakpointInterception) -> some View {
    VStack(spacing: AppLayout.Padding.md) {
      Label("Paused at a breakpoint", systemImage: AppliedRule.Kind.breakpoint.glyph)
        .font(.appHeadline)
        .foregroundStyle(AppliedRule.Kind.breakpoint.tint)
      Text("Edit or resume it in the breakpoint queue to get the response.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Button("Open Breakpoint Queue") { openQueue(at: interception) }
        .buttonStyle(.lensPrimary)
        .accessibilityIdentifier("requestWindowOpenBreakpointQueue")
    }
    .padding(AppLayout.Padding.lg)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func interception(of transaction: HttpTransaction) -> BreakpointInterception? {
    breakpointEngine.activeInterceptions.first { $0.transactionId == transaction.id }
  }

  private func openQueue(at interception: BreakpointInterception) {
    appState.showBreakpointQueue(
      at: interception.id,
      orderedIds: breakpointEngine.activeInterceptions.map(\.id),
    )
  }
}

extension AppState {
  func showsResponse(to transactionID: UUID) -> Bool {
    trafficMirror.untrackedTransaction(byId: transactionID)?.statusCode != nil
      && !breakpointMirror.activeInterceptions.contains { $0.transactionId == transactionID }
  }
}
