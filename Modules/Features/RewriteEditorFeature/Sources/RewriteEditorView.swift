import ButtonsUI
import CodeEditorUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import RuleDevicesFeature
import RuleEditorUI
import RulesClient
import SwiftUI
import TooltipUI

public struct RewriteEditorView: View {
  @Bindable var store: StoreOf<RewriteEditorFeature>
  let isInline: Bool
  let source: RuleSourceRequest?
  let failedCount: Int
  @State private var isWhenExpanded = false
  @FocusState private var focusedField: RuleEditorField?

  public init(
    store: StoreOf<RewriteEditorFeature>,
    isInline: Bool = true,
    source: RuleSourceRequest? = nil,
    failedCount: Int = 0,
  ) {
    self.store = store
    self.isInline = isInline
    self.source = source
    self.failedCount = failedCount
  }

  public var body: some View {
    RuleEditorLayout(
      isInline: isInline,
      spacing: AppLayout.Padding.xl,
      failedCount: failedCount,
      blockedField: store.blockedField,
      blockedCount: store.inPlaceSave.blockedCount,
      focusedField: $focusedField,
      isWhenExpanded: $isWhenExpanded,
    ) {
      header
    } content: {
      whenSection
      thenSection

      if let saveError = store.saveError {
        RuleSaveErrorLabel(saveError)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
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
      showsSaveBlockedReason: store.showsSaveBlockedReason,
      systemImage: AppliedRule.Kind.rewrite.outlineGlyph,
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
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Text("Then")
        .font(.appBody.weight(.semibold))
        .foregroundStyle(.secondary)
      if store.actions.isEmpty {
        Text("Add an action to change a header, body, URL, or status code.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      ForEach($store.actions) { $action in
        actionRow(action: $action)
      }
      Button {
        store.send(.addActionTapped)
      } label: {
        Label("Add Action", systemImage: "plus")
      }
      .buttonStyle(.borderless)
      .ignoresActivatingClickInSheet()
    }
    .disabled(store.isSaving || store.isReadOnly)
  }

  private func actionRow(action: Binding<RewriteAction>) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      HStack(spacing: AppLayout.Padding.sm) {
        Text("\((store.actions.firstIndex(where: { $0.id == action.wrappedValue.id }) ?? 0) + 1).")
          .font(.appCaption.monospacedDigit())
          .foregroundStyle(.secondary)
        Picker("Type", selection: action.type) {
          ForEach(RewriteActionType.allCases) { type in
            Text(actionTypeLabel(type)).tag(type)
          }
        }
        .labelsHidden()
        .accessibilityLabel("Action type")
        .frame(maxWidth: 200)
        .onChange(of: action.wrappedValue.type) { _, type in
          if type == .setStatusCode {
            action.wrappedValue.phase = .response
          }
          if type == .modifyURL {
            action.wrappedValue.phase = .request
          }
        }

        Picker("Phase", selection: action.phase) {
          ForEach(RewritePhase.allCases) { phase in
            Text(phase == .request ? "Request" : "Response").tag(phase)
          }
        }
        .labelsHidden()
        .accessibilityLabel("Request or response")
        .frame(maxWidth: 160)

        Spacer(minLength: 0)

        Button {
          store.send(.removeActionTapped(action.wrappedValue.id))
        } label: {
          Image(systemName: "minus.circle")
            .foregroundStyle(Color.lensTextDanger)
        }
        .buttonStyle(.borderless)
        .allowsWindowActivationEvents(false)
        .lensTooltip("Remove action")
        .accessibilityLabel("Remove action")
      }

      actionFields(action: action)
      if let message = RewriteEditorFeature.State.actionValidationError(action.wrappedValue) {
        Label(message, systemImage: "exclamationmark.circle")
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(AppLayout.Padding.md)
    .background(Color("AppSurfaceSecondary", bundle: .main), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
    .textFieldStyle(.roundedBorder)
    .ruleEditorPart(.field(.action(action.wrappedValue.id)))
  }

  @ViewBuilder
  private func actionFields(action: Binding<RewriteAction>) -> some View {
    let field = RuleEditorField.action(action.wrappedValue.id)
    switch action.wrappedValue.type {
    case .addHeader, .modifyHeader:
      HStack {
        TextField("Header Name", text: action.headerName)
          .focused($focusedField, equals: field)
        TextField("Header Value", text: action.headerValue)
      }

    case .removeHeader:
      TextField("Header Name", text: action.headerName)
        .focused($focusedField, equals: field)

    case .replaceBody:
      ReplacementBodyEditor(text: action.bodyContent)

    case .modifyBody, .modifyURL:
      HStack {
        TextField("Find", text: action.findPattern)
          .focused($focusedField, equals: field)
        TextField("Replace", text: action.replaceString)
      }
      Toggle("Use Regex", isOn: action.useRegex)
        .toggleStyle(.lensCheckbox)
      if action.wrappedValue.type == .modifyURL {
        Text(
          "Finds in the whole URL. Replace https://api.example.com with http://localhost:8080 to send requests to another server."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }

    case .setStatusCode:
      HStack {
        Text("Status Code")
        StatusCodeField(statusCode: action.statusCode)
          .focused($focusedField, equals: field)
          .frame(width: 80)
      }
    }
  }

  private func actionTypeLabel(_ type: RewriteActionType) -> String {
    switch type {
    case .addHeader: String(localized: "Add Header")
    case .removeHeader: String(localized: "Remove Header")
    case .modifyHeader: String(localized: "Modify Header")
    case .replaceBody: String(localized: "Replace Body")
    case .modifyBody: String(localized: "Modify Body")
    case .modifyURL: String(localized: "Modify URL")
    case .setStatusCode: String(localized: "Set Status Code")
    }
  }
}

private struct StatusCodeField: View {
  @Binding var statusCode: UInt
  @State private var text: String

  init(statusCode: Binding<UInt>) {
    _statusCode = statusCode
    _text = State(initialValue: String(statusCode.wrappedValue))
  }

  private var typedCode: UInt {
    UInt(text.trimmingCharacters(in: .whitespaces)) ?? 0
  }

  var body: some View {
    TextField("Status Code", text: $text)
      .labelsHidden()
      .textFieldStyle(.roundedBorder)
      .onChange(of: text) { statusCode = typedCode }
  }
}

private struct ReplacementBodyEditor: View {
  @Binding var text: String
  @State private var format: CodeEditorFormat

  init(text: Binding<String>) {
    _text = text
    _format = State(initialValue: .detect(body: text.wrappedValue, contentType: nil))
  }

  var body: some View {
    BodyEditor(
      text: $text,
      format: $format,
      formats: [.json, .text],
      height: 160,
      resizableAs: .rewrite,
      accessibilityLabel: Text("Replacement body"),
    )
  }
}
