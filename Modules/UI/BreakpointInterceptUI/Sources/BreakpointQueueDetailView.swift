import ButtonsUI
import DesignTokens
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TransactionDetailUI

public struct BreakpointQueueDetailView: View {
  let interception: BreakpointInterception
  @Bindable var editorStore: BreakpointQueueEditorStore
  let listedCount: Int
  let answer: (BreakpointQueueAnswer) -> Void

  public init(
    interception: BreakpointInterception,
    editorStore: BreakpointQueueEditorStore,
    listedCount: Int,
    answer: @escaping (BreakpointQueueAnswer) -> Void,
  ) {
    self.interception = interception
    self.editorStore = editorStore
    self.listedCount = listedCount
    self.answer = answer
  }

  public var body: some View {
    VStack(spacing: 0) {
      identityBar
      Divider()
      editor
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { FieldUndo(interceptionID: interception.id) }
      Divider()
      BreakpointQueueActionBar(
        interception: interception,
        editorStore: editorStore,
        listedCount: listedCount,
        answer: answer,
      )
    }
    .transaction(value: interception.id) { $0.animation = nil }
  }

  private var identityBar: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "hand.raised.fill")
        .foregroundStyle(.orange)
        .accessibilityHidden(true)

      MethodBadge(method: interception.method)
        .fixedSize()

      Text(pathText)
        .font(.appBody.weight(.semibold))
        .lineLimit(1)
        .truncationMode(.middle)
        .layoutPriority(1)

      Text(interception.phase == .request ? "Request" : "Response")
        .font(.appCaption.weight(.semibold))
        .foregroundStyle(.orange)

      HeldRuleName(rule: interception.matchedRule)

      Spacer(minLength: AppLayout.Padding.sm)

      BreakpointWaitingLabel(since: interception.createdAt)
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
  }

  @ViewBuilder
  private var editor: some View {
    let requestState = editorStore.requestState(for: interception)
    switch interception.phase {
    case .request:
      RequestInterceptView(
        interceptionID: interception.id,
        editable: true,
        method: interception.method,
        url: interception.url,
        headers: interception.headers,
        bodyData: interception.body,
        editState: requestState,
        selectedTab: $editorStore[requestHasBody: requestState.hasBodyToEdit],
      )

    case .response:
      let responseState = editorStore.responseState(for: interception)
      let opensOnRequestBody = requestState.hasBodyToEdit && requestState.body.reading == nil
      SideBySideHalves(shareKey: "queueRequestShare", initialShare: 0.4, identifier: "heldResponse") {
        RequestInterceptView(
          interceptionID: interception.id,
          editable: false,
          method: interception.method,
          url: interception.url,
          headers: interception.requestHeaders ?? [],
          bodyData: interception.requestBody,
          editState: requestState,
          selectedTab: $editorStore[requestHasBody: opensOnRequestBody],
        )
      } response: {
        ResponseInterceptView(
          interceptionID: interception.id,
          editState: responseState,
          selectedTab: $editorStore[responseHasBody: responseState.hasBodyToEdit],
        )
      }
    }
  }

  private var pathText: String {
    guard let url = URL(string: interception.url) else { return interception.url }
    let path = url.path.isEmpty ? "/" : url.path
    return path + (url.query.map { "?\($0)" } ?? "")
  }
}

private struct HeldRuleName: View {
  let rule: BreakpointRule
  @Environment(\.ruleLinks) private var ruleLinks

  var body: some View {
    let link = link
    if link.opens {
      Button { ruleNameTapped() } label: {
        name(link.title)
          .padding(.horizontal, AppLayout.Padding.xs)
          .padding(.vertical, AppLayout.Padding.xxs)
          .contentShape(Rectangle())
          .hoverHighlight()
      }
      .buttonStyle(.plain)
      .padding(.horizontal, -AppLayout.Padding.xs)
      .padding(.vertical, -AppLayout.Padding.xxs)
      .accessibilityHint("Opens the rule on the Rules page")
      .accessibilityIdentifier("heldRuleName")
    } else {
      name(link.title)
    }
  }

  private func name(_ title: String) -> some View {
    Text(verbatim: title)
      .font(.appCaption)
      .foregroundStyle(.secondary)
      .lineLimit(1)
  }

  private var link: RuleLink {
    RuleLink(
      id: .current(rule.id),
      ruleID: rule.id,
      kind: .breakpoint,
      name: rule.name,
      place: ruleLinks?.places([rule.id])[rule.id],
    )
  }

  private func ruleNameTapped() {
    SecondClickGuard.shared.start()
    ruleLinks?.open(rule.id)
  }
}

@Observable
@MainActor
public final class BreakpointQueueEditorStore {
  public init() {
  }

  var requestTab: RequestInterceptTab?
  var responseTab: ResponseInterceptTab?
  @ObservationIgnored private var requestStates: [UUID: RequestEditState] = [:]
  @ObservationIgnored private var responseStates: [UUID: ResponseEditState] = [:]

  subscript(requestHasBody hasBody: Bool) -> RequestInterceptTab {
    get { requestTab ?? (hasBody ? .body : .headers) }
    set { requestTab = newValue }
  }

  subscript(responseHasBody hasBody: Bool) -> ResponseInterceptTab {
    get { responseTab ?? (hasBody ? .body : .headers) }
    set { responseTab = newValue }
  }

  func requestState(for interception: BreakpointInterception) -> RequestEditState {
    if let state = requestStates[interception.id] {
      return state
    }

    let state =
      switch interception.phase {
      case .request:
        RequestEditState(
          method: interception.method,
          url: interception.url,
          headers: interception.headers,
          body: interception.body,
        )

      case .response:
        RequestEditState(
          method: interception.method,
          url: interception.url,
          headers: interception.requestHeaders ?? [],
          body: interception.requestBody,
        )
      }
    requestStates[interception.id] = state
    return state
  }

  func responseState(for interception: BreakpointInterception) -> ResponseEditState {
    if let state = responseStates[interception.id] {
      return state
    }
    let state = ResponseEditState(
      requestMethod: interception.method,
      headers: interception.headers,
      body: interception.body,
      statusCode: interception.statusCode,
      statusMessage: interception.statusMessage,
    )
    responseStates[interception.id] = state
    return state
  }

  func isEdited(_ interception: BreakpointInterception) -> Bool {
    switch interception.phase {
    case .request: requestState(for: interception).isEdited
    case .response: responseState(for: interception).isEdited
    }
  }

  public func edited(_ interception: BreakpointInterception) -> BreakpointInterception? {
    switch interception.phase {
    case .request:
      guard let state = requestStates[interception.id], state.isEdited else { return nil }
      return state.buildModifiedInterception(from: interception)

    case .response:
      guard let state = responseStates[interception.id], state.isEdited else { return nil }
      return state.buildModifiedInterception(from: interception)
    }
  }

  public func reconcile(activeIds: Set<UUID>) {
    requestStates = requestStates.filter { activeIds.contains($0.key) }
    responseStates = responseStates.filter { activeIds.contains($0.key) }
  }
}
