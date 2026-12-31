import AlertUI
import AppKit
import ButtonsUI
import DesignTokens
import MotionUI
import ProxyEngine
import SearchFieldUI
import SwiftUI
import TooltipUI

public struct RuleEditorHeader: View {
  @Binding var name: String
  let placeholder: String
  @Binding var isEnabled: Bool
  let canSwitch: Bool
  let hasChanges: Bool
  let isSaving: Bool
  let isReadOnly: Bool
  let saveBlockedReason: String?
  var showsSaveBlockedReason = true
  var systemImage: String?
  var isInline = false
  var isSavingInPlace = false
  var isSaveUnderWay = false
  var savedCount = 0
  var blockedCount = 0
  let onClose: () -> Void
  let onSave: () -> Void
  let onSaveInPlace: () -> Void

  @State private var showsSaving = false
  @State private var showsSaved = false
  @State private var hidesSaved: Task<Void, Never>?

  public init(
    name: Binding<String>,
    placeholder: String,
    isEnabled: Binding<Bool>,
    canSwitch: Bool,
    hasChanges: Bool,
    isSaving: Bool,
    isReadOnly: Bool,
    saveBlockedReason: String?,
    showsSaveBlockedReason: Bool = true,
    systemImage: String? = nil,
    isInline: Bool = false,
    isSavingInPlace: Bool = false,
    isSaveUnderWay: Bool = false,
    savedCount: Int = 0,
    blockedCount: Int = 0,
    onClose: @escaping () -> Void,
    onSave: @escaping () -> Void,
    onSaveInPlace: @escaping () -> Void,
  ) {
    _name = name
    self.placeholder = placeholder
    _isEnabled = isEnabled
    self.canSwitch = canSwitch
    self.hasChanges = hasChanges
    self.isSaving = isSaving
    self.isReadOnly = isReadOnly
    self.saveBlockedReason = saveBlockedReason
    self.showsSaveBlockedReason = showsSaveBlockedReason
    self.systemImage = systemImage
    self.isInline = isInline
    self.isSavingInPlace = isSavingInPlace
    self.isSaveUnderWay = isSaveUnderWay
    self.savedCount = savedCount
    self.blockedCount = blockedCount
    self.onClose = onClose
    self.onSave = onSave
    self.onSaveInPlace = onSaveInPlace
  }

  public var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: AppLayout.Padding.md) {
        nameField.frame(minWidth: 200)
        controls
      }
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        nameField
        HStack {
          Spacer(minLength: 0)
          controls
        }
      }
    }
    .background {
      if isInline {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture {
            if !isSaving {
              onClose()
            }
          }
      }
    }
    .background {
      if !isReadOnly {
        saveKeys
      }
    }
    .ruleEditorPart(.header)
    .onChange(of: savedCount) { savedInPlace() }
    .onChange(of: blockedCount) { saveBlocked() }
    .task(id: isSaveUnderWay) { await saveUnderWayChanged() }
  }

  private var saveKeys: some View {
    VStack {
      Button("Save Changes") { saveKeyPressed(onSaveInPlace) }
        .keyboardShortcut("s", modifiers: .command)
        .focusable(false)
      Button("Save Rule") { saveKeyPressed(onSave) }
        .keyboardShortcut(.return, modifiers: .command)
        .focusable(false)
    }
    .disabled(isSaving)
    .opacity(0)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func saveKeyPressed(_ save: () -> Void) {
    if let window = NSApp.currentEvent?.window, LensDialogPresence.takesKeys(in: window) {
      return
    }
    save()
  }

  private var nameField: some View {
    HStack(alignment: .center, spacing: AppLayout.Padding.md) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.appBody)
          .foregroundStyle(.secondary)
          .frame(width: 24)
      }
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        TextField("Rule name", text: $name, prompt: Text(placeholder))
          .textFieldStyle(.lensField(font: .body.weight(.medium)))
          .disabled(isSaving || isReadOnly)
          .accessibilityLabel("Rule name")
          .accessibilityHint("Optional. Left empty, the rule is named \(placeholder).")
        Text(caption)
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      .frame(minHeight: 32, alignment: .leading)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var caption: String {
    if isReadOnly {
      return String(localized: "Read only")
    }
    if isSavingInPlace, showsSaving {
      return String(localized: "Saving…")
    }
    if hasChanges {
      return String(localized: "Unsaved changes")
    }
    if showsSaved {
      return String(localized: "rule.saved", defaultValue: "Saved")
    }
    return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? String(localized: "Name optional: Lens names it from what it matches")
      : String(localized: "Rule name")
  }

  private func savedInPlace() {
    showsSaved = true
    AccessibilityNotification.Announcement(String(localized: "rule.saved", defaultValue: "Saved")).post()
    hidesSaved?.cancel()
    hidesSaved = Task {
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled {
        showsSaved = false
      }
    }
  }

  private func saveBlocked() {
    if let saveBlockedReason {
      AccessibilityNotification.Announcement(saveBlockedReason).post()
    }
  }

  private func saveUnderWayChanged() async {
    showsSaving = false
    guard isSaveUnderWay else { return }
    try? await Task.sleep(for: .milliseconds(300))
    if !Task.isCancelled {
      showsSaving = true
    }
  }

  private var controls: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if let saveBlockedReason, showsSaveBlockedReason, !isReadOnly {
        Label(saveBlockedReason, systemImage: "exclamationmark.circle")
          .font(.appCaption)
          .foregroundStyle(Color.lensTextWarning)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: 240, alignment: .trailing)
          .lensTooltip(verbatim: saveBlockedReason)
      }
      Toggle("Enabled", isOn: $isEnabled)
        .toggleStyle(.lensSwitch)
        .controlSize(.small)
        .disabled(isSaving || !canSwitch || (isSaveUnderWay && showsSaving))
      if !isInline {
        Button(isReadOnly ? "Close" : "Cancel", action: onClose)
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(.cancelAction)
          .disabled(isSaving)
      }
      if !isReadOnly {
        Button(isSaving ? "Saving…" : "Save Rule") { saveKeyPressed(onSave) }
          .buttonStyle(.lensPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(saveBlockedReason != nil || isSaving)
          .lensTooltip(
            verbatim: saveBlockedReason ?? String(localized: "Save and Close"),
            shortcut: saveBlockedReason == nil ? "⌘↩" : nil,
          )
      }
      if isInline {
        Button(action: onClose) {
          Image(systemName: "chevron.up")
            .font(.appCaption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .disabled(isSaving)
        .lensTooltip("Close (Esc)")
        .accessibilityLabel("Close rule")
      }
    }
    .fixedSize()
  }
}

public struct RuleMatchFields: View {
  @Binding var pattern: String
  @Binding var method: String
  @Binding var mode: MatchMode
  var allowsEmptyPattern = true
  let focusedField: FocusState<RuleEditorField?>.Binding

  public init(
    pattern: Binding<String>,
    method: Binding<String>,
    mode: Binding<MatchMode>,
    allowsEmptyPattern: Bool = true,
    focusedField: FocusState<RuleEditorField?>.Binding,
  ) {
    _pattern = pattern
    _method = method
    _mode = mode
    self.allowsEmptyPattern = allowsEmptyPattern
    self.focusedField = focusedField
  }

  private let methods = ["Any", "GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"]

  private var hint: String {
    switch (mode, allowsEmptyPattern) {
    case (.glob, true): String(localized: "* matches any text; ? matches one character. Leave empty for any URL.")
    case (.glob, false): String(localized: "* matches any text; ? matches one character.")
    case (.regex, true): String(localized: "Case-insensitive regular expression. Leave empty for any URL.")
    case (.regex, false): String(localized: "Case-insensitive regular expression.")
    }
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppLayout.Padding.sm) {
          methodPicker
          patternField.frame(minWidth: 180)
          modePicker
        }
        VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
          patternField
          HStack(spacing: AppLayout.Padding.sm) {
            methodPicker
            modePicker
          }
        }
      }
      Text(hint)
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .ruleEditorPart(.field(.pattern))
  }

  private var patternField: some View {
    TextField("URL pattern", text: $pattern, prompt: Text("api.example.com/orders/*"))
      .textFieldStyle(.lensField(font: .appMonoSmall))
      .focused(focusedField, equals: .pattern)
      .accessibilityLabel("URL pattern")
  }

  private var methodPicker: some View {
    Picker("Method", selection: $method) {
      ForEach(methods, id: \.self) { method in
        Text(method == "Any" ? String(localized: "rule.method.any", defaultValue: "Any") : method).tag(method)
      }
    }
    .labelsHidden()
    .frame(width: 104)
  }

  private var modePicker: some View {
    Picker("Match as", selection: $mode) {
      Text("Wildcard").tag(MatchMode.glob)
      Text("Regex").tag(MatchMode.regex)
    }
    .labelsHidden()
    .frame(width: 116)
  }
}
