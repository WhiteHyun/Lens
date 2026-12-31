import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import RuleEditorUI
import RulesClient
import SwiftUI

public struct MapLocalEditorView: View {
  @Bindable var store: StoreOf<MapLocalEditorFeature>
  let isInline: Bool
  let source: RuleSourceRequest?
  let failedCount: Int
  @State private var isWhenExpanded = false
  @FocusState private var focusedField: RuleEditorField?
  var matchesUsed: (used: Int, limit: Int)?
  var onResetMatchCount: (() -> Void)?

  public init(
    store: StoreOf<MapLocalEditorFeature>,
    isInline: Bool = true,
    source: RuleSourceRequest? = nil,
    failedCount: Int = 0,
    matchesUsed: (used: Int, limit: Int)? = nil,
    onResetMatchCount: (() -> Void)? = nil,
  ) {
    self.store = store
    self.isInline = isInline
    self.source = source
    self.failedCount = failedCount
    self.matchesUsed = matchesUsed
    self.onResetMatchCount = onResetMatchCount
  }

  private var isDisabled: Bool {
    store.isReadOnly || store.isSaving
  }

  public var body: some View {
    RuleEditorLayout(
      isInline: isInline,
      spacing: AppLayout.Padding.xl,
      failedCount: failedCount,
      blockedField: store.draft.blockedField,
      blockedCount: store.inPlaceSave.blockedCount,
      focusedField: $focusedField,
      isWhenExpanded: $isWhenExpanded,
    ) {
      header
    } content: {
      MapLocalWhenCard(
        store: store,
        source: source,
        isExpanded: $isWhenExpanded,
        focusedField: $focusedField,
        isDisabled: isDisabled,
        matchesUsed: matchesUsed,
        onResetMatchCount: onResetMatchCount,
      )
      Divider()
      MapLocalRespondCard(store: store, focusedField: $focusedField)
        .disabled(isDisabled)
      footer
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var header: some View {
    RuleEditorHeader(
      name: $store.draft.nameField,
      placeholder: store.draft.automaticName,
      isEnabled: $store.isOn.sending(\.enabledToggled),
      canSwitch: store.canSwitch && !store.needsLocalFile,
      hasChanges: store.hasChanges,
      isSaving: store.isSaving,
      isReadOnly: store.isReadOnly,
      saveBlockedReason: store.saveBlockedReason,
      systemImage: AppliedRule.Kind.mapLocal.outlineGlyph,
      isInline: isInline,
      isSavingInPlace: store.isSavingInPlace,
      isSaveUnderWay: store.inPlaceSave.isUnderWay,
      savedCount: store.inPlaceSave.savedCount,
      blockedCount: store.inPlaceSave.blockedCount,
      onClose: { store.send(.closeTapped) },
      onSave: { store.send(.saveTapped) },
      onSaveInPlace: { store.send(.saveShortcutPressed) },
    )
  }

  @ViewBuilder
  private var footer: some View {
    if let saveError = store.saveError {
      RuleSaveErrorLabel(saveError)
    }

    if store.isReadOnly, store.draft.responseSource == .localFile {
      Button("Choose Local File…") { store.send(.chooseLocalFileTapped) }
        .buttonStyle(.lensQuiet)
    }
  }
}
