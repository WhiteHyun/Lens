import AlertUI
import BreakpointEditorFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RuleEditorFeature
import RulesClient
import SwiftUI
import ToastUI
import TooltipUI
import TransactionDetailUI

public struct TransactionRuleMenu: View {
  let transaction: HttpTransaction
  let access: SpaceAccess
  let spaceId: UUID
  let showsIcons: Bool
  @Binding var draft: TransactionRuleDraft?
  @Environment(\.duplicateCallContext) private var origin
  @Environment(\.ruleEditorRules) private var rules
  @Environment(\.trafficBodyLoader) private var bodies

  public init(
    transaction: HttpTransaction,
    access: SpaceAccess,
    spaceId: UUID,
    showsIcons: Bool = true,
    draft: Binding<TransactionRuleDraft?>,
  ) {
    self.transaction = transaction
    self.access = access
    self.spaceId = spaceId
    self.showsIcons = showsIcons
    _draft = draft
  }

  public var body: some View {
    Menu {
      if showsIcons {
        items
      } else {
        items.labelStyle(.titleOnly)
      }
    } label: {
      Label("Create Rule", systemImage: "slider.horizontal.3")
    }
    .disabled(transaction.method == "CONNECT" || !access.canPersistWorkspaceChanges)
    .accessibilityIdentifier("transactionCreateRule")
  }

  @ViewBuilder
  private var items: some View {
    mapLocalItem
    Button("Rewrite…", systemImage: AppliedRule.Kind.rewrite.outlineGlyph) { create(.rewrite) }
    Button("Breakpoint…", systemImage: AppliedRule.Kind.breakpoint.outlineGlyph) { create(.breakpoint) }
  }

  private var mapLocalItem: some View {
    let edits = ruleToEdit != nil
    return Button(
      edits ? "Edit Map Local Rule…" : "Map Local…",
      systemImage: AppliedRule.Kind.mapLocal.outlineGlyph,
    ) { mapLocalTapped() }
      .disabled(!edits && (transaction.statusCode == nil || transaction.isWebSocket))
  }

  private var ruleToEdit: MapLocalRule? {
    guard origin?.isLive != false else { return nil }
    return TransactionRuleDraft.ruleToEdit(for: transaction, in: spaceId, rules: rules)
  }

  private func mapLocalTapped() {
    guard let rule = ruleToEdit else { return create(.mapLocal) }
    guard access.canPersistWorkspaceChanges else { return }
    draft = TransactionRuleDraft(editing: rule, transaction: transaction, spaceId: spaceId)
  }

  private func create(_ kind: RuleTree.Kind) {
    guard access.canPersistWorkspaceChanges else { return }
    bodies.then(transaction) { transaction in
      draft = TransactionRuleDraft(kind: kind, transaction: transaction, spaceId: spaceId)
    }
  }
}

public struct TransactionRuleSheet: ViewModifier {
  @Binding var draft: TransactionRuleDraft?
  let access: SpaceAccess
  let spaceId: UUID
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(\.ruleEditorRules) private var rules

  public init(draft: Binding<TransactionRuleDraft?>, access: SpaceAccess, spaceId: UUID) {
    _draft = draft
    self.access = access
    self.spaceId = spaceId
  }

  public func body(content: Content) -> some View {
    content
      .sheet(item: $draft) { context in
        TransactionRuleEditor(context: context, isBreakpointArmed: breakpointEngine.isArmed, rules: rules) {
          if draft?.id == context.id {
            draft = nil
          }
        }
        .buttonsIgnoreActivatingClick()
      }
      .onChange(of: spaceId) { _, _ in draft = nil }
      .onChange(of: access) { _, access in
        if !access.canPersistWorkspaceChanges {
          draft = nil
        }
      }
  }
}

struct TransactionRuleEditor: View {
  let context: TransactionRuleDraft
  let rules: RulesClient?
  let onClose: () -> Void
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(\.ruleLinks) private var ruleLinks
  @Environment(TrafficStore.self) private var trafficStore
  @State private var store: StoreOf<RuleEditorSheet>

  init(
    context: TransactionRuleDraft,
    isBreakpointArmed: Bool,
    rules: RulesClient?,
    onClose: @escaping () -> Void,
  ) {
    self.context = context
    self.rules = rules
    self.onClose = onClose
    _store = State(initialValue: Self.makeStore(for: context, isBreakpointArmed: isBreakpointArmed, rules: rules))
  }

  static func makeStore(
    for context: TransactionRuleDraft,
    isBreakpointArmed: Bool,
    rules: RulesClient?,
  ) -> StoreOf<RuleEditorSheet> {
    let editor = editor(for: context, isBreakpointArmed: isBreakpointArmed)
    if rules == nil {
      reportIssue("Create Rule has no rules client: set `ruleEditorRules` on the window, or Save always fails.")
    }
    return Store(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      if let rules {
        $0.rules = rules
      }
    }
  }

  var body: some View {
    @Bindable var store = store
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      Text(context.title)
        .font(.appHeadline)
        .padding(.horizontal, AppLayout.Padding.xl)
      editor
        .environment(trafficStore)
    }
    .padding(.top, AppLayout.Padding.xl)
    .frame(width: 680, height: 620)
    .background(Color.lensBackgroundDefault)
    .interactiveDismissDisabled(store.editor.hasChanges || store.editor.isBusy)
    .lensAlert($store.scope(state: \.alert, action: \.alert))
    .task { await store.send(.task).finish() }
    .onChange(of: breakpointEngine.isArmed, initial: true) { _, isArmed in breakpointsSwitched(isArmed) }
    .onChange(of: store.isFinished) { _, isFinished in
      if isFinished {
        sheetFinished()
      }
    }
  }

  private func breakpointsSwitched(_ isArmed: Bool) {
    guard case .breakpoint = store.editor else { return }
    store.send(.editor(.breakpoint(.armedChanged(isArmed))))
  }

  private func sheetFinished() {
    if let rule = store.addedRule {
      let toast = AddedRuleToast(rule, ahead: ruleAhead(of: rule))
      ToastCenter.shared.show(toast.message, action: toast.actionTitle) { [rules, ruleLinks] in
        toast.actionTapped(rules: rules, ruleLinks: ruleLinks)
      }
    }
    onClose()
  }

  private func ruleAhead(of rule: AddedRule) -> String? {
    switch rule {
    case .mapLocal, .savedMapLocal: break
    case .breakpoint, .rewrite: return nil
    }
    let request = context.source.request
    let ahead = rules?.mapLocalRuleAhead(rule.id, request.matchingURL, request.method, request.sender)
    return ahead.map { MapLocalRuleSummary.displayName(for: $0) }
  }

  @ViewBuilder
  private var editor: some View {
    let source = context.source
    let failedCount = store.failedCount
    switch store.scope(state: \.editor, action: \.editor).case {
    case let .breakpoint(store):
      BreakpointEditorView(store: store, isInline: false, source: source, failedCount: failedCount)

    case let .mapLocal(store):
      MapLocalEditorView(store: store, isInline: false, source: source, failedCount: failedCount)

    case let .rewrite(store):
      RewriteEditorView(store: store, isInline: false, source: source, failedCount: failedCount)
    }
  }

  private static func editor(for context: TransactionRuleDraft, isBreakpointArmed: Bool) -> RuleEditor.State {
    switch context.rule {
    case let .breakpoint(rule):
      .breakpoint(BreakpointEditorFeature.State(
        rule: rule,
        spaceId: context.spaceId,
        id: rule.id,
        isArmed: isBreakpointArmed,
        isNew: true,
      ))

    case let .mapLocal(rule):
      .mapLocal(MapLocalEditorFeature.State(
        mode: context.isSaved ? .edit(rule) : .create(prefill: rule),
        spaceId: context.spaceId,
        id: rule.id,
      ))

    case let .rewrite(rule):
      .rewrite(RewriteEditorFeature.State(rule: rule, spaceId: context.spaceId, id: rule.id, isNew: true))
    }
  }
}

extension EnvironmentValues {
  @Entry public var ruleEditorRules: RulesClient?
}
