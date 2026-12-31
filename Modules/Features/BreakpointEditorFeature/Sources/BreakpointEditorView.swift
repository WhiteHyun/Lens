import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import ProxyEngine
import RuleDevicesFeature
import RuleEditorUI
import RulesClient
import SwiftUI

public struct BreakpointEditorView: View {
  @Bindable var store: StoreOf<BreakpointEditorFeature>
  let isInline: Bool
  let source: RuleSourceRequest?
  let failedCount: Int
  @State private var showsArmLine: Bool
  @State private var isWhenExpanded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focusedField: RuleEditorField?

  public init(
    store: StoreOf<BreakpointEditorFeature>,
    isInline: Bool = true,
    source: RuleSourceRequest? = nil,
    failedCount: Int = 0,
  ) {
    self.store = store
    self.isInline = isInline
    self.source = source
    self.failedCount = failedCount
    _showsArmLine = State(initialValue: !store.isArmed)
  }

  public var body: some View {
    RuleEditorLayout(
      isInline: isInline,
      spacing: AppLayout.Padding.lg,
      failedCount: failedCount,
      blockedField: store.blockedField,
      blockedCount: store.inPlaceSave.blockedCount,
      focusedField: $focusedField,
      isWhenExpanded: $isWhenExpanded,
    ) {
      header
    } content: {
      if isInline {
        Divider()
      }
      whenSection
      thenSection

      if showsArmLine {
        armLine
          .transition(.opacity)
      }

      if let saveError = store.saveError {
        RuleSaveErrorLabel(saveError)
      }
    }
    .task(id: store.isArmed) { await armedChanged() }
  }

  private var header: some View {
    RuleEditorHeader(
      name: $store.name,
      placeholder: store.placeholderName,
      isEnabled: $store.isEnabled.sending(\.enabledToggled),
      canSwitch: store.canSwitch,
      hasChanges: store.hasChanges,
      isSaving: store.isSaving,
      isReadOnly: store.isReadOnly,
      saveBlockedReason: store.saveBlockedReason,
      systemImage: AppliedRule.Kind.breakpoint.outlineGlyph,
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

  private var whenSection: some View {
    let rule = store.draftRule
    return RuleWhenSection(
      matcher: RuleMatchTest(pattern: rule.matchPattern, method: rule.matchMethod, mode: rule.matchMode),
      devices: store.sentFrom.whenDevices,
      source: source,
      isExpanded: $isWhenExpanded,
    ) {
      RuleMatchFields(
        pattern: $store.matchPattern,
        method: $store.matchMethod,
        mode: $store.matchMode,
        focusedField: $focusedField,
      )
      .disabled(store.isSaving || store.isReadOnly)
      RuleSentFromRow(
        store: store.scope(state: \.sentFrom, action: \.sentFrom),
        isDisabled: store.isSaving,
      )
    }
  }

  private var thenSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Then pause")
        .font(.appBody.weight(.semibold))
        .foregroundStyle(.secondary)

      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppLayout.Padding.lg) { pauseFields }
        VStack(alignment: .leading, spacing: AppLayout.Padding.sm) { pauseFields }
      }
      .disabled(store.isSaving || store.isReadOnly)
    }
  }

  private func armedChanged() async {
    let isOff = !store.isArmed
    guard showsArmLine != isOff else { return }
    if !isOff {
      try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
      guard !Task.isCancelled else { return }
    }
    withAnimation(Animation.lensToggle.unlessReduced(reduceMotion)) {
      showsArmLine = isOff
    }
  }

  private var armLine: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Toggle("Breakpoints Armed", isOn: $store.isArmed.sending(\.armToggled))
        .toggleStyle(.lensSwitch)
        .controlSize(.small)
        .labelsHidden()
        .accessibilityIdentifier("breakpointEditorArmToggle")
      Text(store.isArmed ? "Breakpoints armed" : "Breakpoints are off")
        .font(.appCaption)
        .foregroundStyle(.secondary)
    }
    .allowsHitTesting(!store.isArmed)
  }

  @ViewBuilder
  private var pauseFields: some View {
    Toggle("Before request reaches server", isOn: $store.interceptRequest)
      .toggleStyle(.lensCheckbox)
    Toggle("Before response reaches client", isOn: $store.interceptResponse)
      .toggleStyle(.lensCheckbox)
  }
}
