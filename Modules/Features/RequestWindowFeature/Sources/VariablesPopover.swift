import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import LensFoundation
import SwiftUI
import TooltipUI

struct RequestMoreMenu: View {
  @Bindable var variables: StoreOf<VariablesEditor>
  @Binding var appliesRules: Bool
  let openInNewWindow: (() -> Void)?
  let isSending: Bool
  let keepOpen: (() -> Void)?
  let saveAs: (() -> Void)?
  let canCopyAsCURL: Bool
  let copyAsCURL: () -> Void
  @Environment(\.isRequestInView) private var isInView

  var body: some View {
    Menu {
      Button("Variables…", systemImage: "curlybraces") {
        variables.send(.binding(.set(\.isPresented, true)))
      }
      .accessibilityIdentifier("requestVariables")
      if let saveAs {
        Button("Save As…", systemImage: "doc.on.doc", action: saveAs)
      }
      Button("Copy as cURL", systemImage: "terminal", action: copyAsCURL)
        .disabled(!canCopyAsCURL)
        .accessibilityIdentifier("requestCopyAsCURL")
      if let keepOpen {
        Button("Keep Open", systemImage: "pin", action: keepOpen)
      }
      if let openInNewWindow {
        Button("Open in New Window", systemImage: "macwindow.badge.plus", action: openInNewWindow)
          .disabled(isSending)
          .accessibilityIdentifier("requestOpenInNewWindow")
      }
      Divider()
      Toggle("Apply Rules", isOn: $appliesRules)
        .accessibilityIdentifier("editRepeatApplyRules")
    } label: {
      Image(systemName: "ellipsis")
        .accessibilityLabel("More")
    }
    .menuStyle(.button)
    .buttonStyle(.lensQuiet)
    .menuIndicator(.hidden)
    .fixedSize()
    .lensTooltip("More")
    .accessibilityIdentifier("requestMoreMenu")
    .popover(isPresented: isInView ? $variables.isPresented : .constant(false), arrowEdge: .bottom) {
      VariablesPopover(store: variables)
    }
  }
}

struct VariablesPopover: View {
  @Bindable var store: StoreOf<VariablesEditor>

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
        Text("Variables").font(.appHeadline)
        Text("Use them as {{name}} in this Space’s requests. Values stay on this Mac.")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if store.rows.isEmpty, store.sharedRows.isEmpty, store.draft == nil {
        if let environment = store.environment {
          layerHeading(Text(verbatim: environment.name))
        }
        Text(
          "No variables yet. Add one, save one from a response with Save from Response, or from Traffic with Save as Variable…."
        )
        .font(.appCaption)
        .foregroundStyle(.tertiary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("variablesEmpty")
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              layerRows(scrolledBy: proxy)
              if let environment = store.environment, !store.sharedRows.isEmpty {
                sharedRows(under: environment)
              }
            }
          }
          .frame(maxHeight: 320)
          .fixedSize(horizontal: false, vertical: true)
          .onChange(of: store.deletingID) { _, id in
            if id != nil {
              proxy.scrollTo(Self.questionID)
            }
          }
        }
      }

      if store.draft == nil {
        Button {
          store.send(.addButtonTapped)
        } label: {
          Label("Add Variable", systemImage: "plus")
        }
        .buttonStyle(.lensQuiet)
        .accessibilityIdentifier("variablesAdd")
      }
    }
    .padding(AppLayout.Padding.lg)
    .frame(width: 380)
    .lensAlert($store.scope(state: \.alert, action: \.alert))
  }

  private func row(_ variable: RequestVariableRecord) -> some View {
    let isHidden = variable.isSecret && !store.revealed.contains(variable.id)
    return HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: variable.name)
          .font(.appMono.weight(.semibold))
          .lineLimit(1)
        Text(isHidden ? Self.dots : variable.value)
          .font(.appMonoSmall)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
        Text(origin(of: variable))
          .font(.appCaption)
          .foregroundStyle(.tertiary)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      if variable.isSecret {
        iconButton(isHidden ? "eye" : "eye.slash", label: isHidden ? "Show Value" : "Hide Value") {
          store.send(.revealButtonTapped(id: variable.id))
        }
      }
      iconButton("pencil", label: "Edit", tooltip: editTooltip, isEnabled: store.canOpenRow) {
        store.send(.editButtonTapped(id: variable.id))
      }
      iconButton("trash", label: "Delete") { deleteButtonTapped(variable.id) }
    }
    .padding(.vertical, AppLayout.Padding.sm)
  }

  private var editTooltip: LocalizedStringResource {
    store.canOpenRow ? "Edit" : "Save or cancel the variable you’re typing first."
  }

  private func deleteRow(_ variable: RequestVariableRecord) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Delete Variable “\(variable.name)”?")
          .font(.system(size: 13, weight: .medium))
          .lineLimit(1)
          .truncationMode(.middle)
        Text(String(localized: "variable.delete.value", defaultValue: "Its value on this Mac is deleted with it."))
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: AppLayout.Padding.sm) {
        Spacer(minLength: 0)
        Button("Cancel") { store.send(.deleteCancelled) }
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(.cancelAction)
        Button("Delete") { deleteConfirmed() }
          .buttonStyle(.lensDanger)
          .disabled(store.isDeleting)
          .accessibilityIdentifier("variableDeleteConfirm")
      }
    }
    .padding(.vertical, AppLayout.Padding.sm)
    .id(Self.questionID)
  }

  private func deleteButtonTapped(_ id: UUID) {
    SecondClickGuard.shared.start()
    store.send(.deleteButtonTapped(id: id))
  }

  private func deleteConfirmed() {
    SecondClickGuard.shared.start()
    store.send(.deleteConfirmed)
  }

  @ViewBuilder
  private func layerRows(scrolledBy proxy: ScrollViewProxy) -> some View {
    if let environment = store.environment {
      layerHeading(Text(verbatim: environment.name))
      if store.rows.isEmpty, store.draft == nil {
        Text("No values for \(environment.name) yet. Requests use the values below.")
          .font(.appCaption)
          .foregroundStyle(.tertiary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, AppLayout.Padding.sm)
          .accessibilityIdentifier("variablesEnvironmentEmpty")
      }
    }
    ForEach(store.rows) { row in
      if let variable = row.variable {
        if let draft = store.draft, draft.id == variable.id {
          VariableDraftRow(store: store, draft: draft, list: proxy)
        } else if store.deletingID == variable.id {
          deleteRow(variable)
        } else {
          self.row(variable)
        }
      } else {
        unsetRow(row.name)
      }
      if let source = row.source {
        sourceRow(source)
      }
      Divider()
    }
    if let draft = store.draft, draft.isNew {
      VariableDraftRow(store: store, draft: draft, list: proxy)
    }
  }

  @ViewBuilder
  private func sharedRows(under environment: RequestEnvironmentRecord) -> some View {
    layerHeading(Text("All Environments"))
      .padding(.top, AppLayout.Padding.md)
    ForEach(store.sharedRows) { row in
      if let variable = row.variable {
        sharedRow(variable, isOverridden: row.isOverridden, environment: environment)
      } else {
        unsetRow(row.name)
      }
      if let source = row.source {
        sourceRow(source)
      }
      Divider()
    }
  }

  private func layerHeading(_ name: Text) -> some View {
    name
      .font(.appCaption.weight(.semibold))
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityAddTraits(.isHeader)
  }

  private func sharedRow(
    _ variable: RequestVariableRecord,
    isOverridden: Bool,
    environment: RequestEnvironmentRecord,
  ) -> some View {
    let isHidden = variable.isSecret && !store.revealed.contains(variable.id)
    return HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: variable.name)
          .font(.appMono.weight(.semibold))
          .lineLimit(1)
          .strikethrough(isOverridden)
        Text(isHidden ? Self.dots : variable.value)
          .font(.appMonoSmall)
          .lineLimit(1)
          .truncationMode(.middle)
          .strikethrough(isOverridden && !isHidden)
          .textSelection(.enabled)
        if isOverridden {
          Text("Overridden")
            .font(.appCaption)
            .foregroundStyle(.tertiary)
        } else {
          Text(origin(of: variable))
            .font(.appCaption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
      }
      .foregroundStyle(isOverridden ? .tertiary : .secondary)
      Spacer(minLength: 0)
      if variable.isSecret {
        iconButton(isHidden ? "eye" : "eye.slash", label: isHidden ? "Show Value" : "Hide Value") {
          store.send(.revealButtonTapped(id: variable.id))
        }
      }
      if !isOverridden {
        Menu {
          Button("Set for \(environment.name)") { store.send(.setForEnvironmentButtonTapped(id: variable.id)) }
            .disabled(!store.canOpenRow)
        } label: {
          Image(systemName: "ellipsis")
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Value actions")
        .accessibilityIdentifier("sharedVariableActions")
      }
    }
    .padding(.vertical, AppLayout.Padding.sm)
    .accessibilityIdentifier(isOverridden ? "sharedVariableOverridden" : "sharedVariable")
  }

  private func unsetRow(_ name: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: name)
        .font(.appMono.weight(.semibold))
        .lineLimit(1)
      Text("Not set")
        .font(.appCaption)
        .foregroundStyle(.tertiary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, AppLayout.Padding.sm)
    .accessibilityIdentifier("variableNotSet")
  }

  private func sourceRow(_ listed: TrafficVariableSourceStore.Listed) -> some View {
    let source = listed.source
    return HStack(spacing: AppLayout.Padding.sm) {
      Text(
        "Updates from \(Text(verbatim: source.host).font(.appMonoSmall)) · \(Text(verbatim: source.expression).font(.appMonoSmall))"
      )
      .font(.appCaption)
      .foregroundStyle(listed.isOn ? .secondary : .tertiary)
      .lineLimit(2)
      .truncationMode(.tail)
      .fixedSize(horizontal: false, vertical: true)
      .lensTooltip(verbatim: source.path.map { source.host + $0 } ?? source.host)
      Spacer(minLength: 0)
      Toggle("Keep Updated", isOn: $store[dynamicMember: \.[sourceIsOn: source.id]])
        .toggleStyle(.lensSwitch)
        .controlSize(.mini)
        .labelsHidden()
        .lensTooltip(listed.isOn ? "Stop updating from traffic on this Mac" : "Update from traffic on this Mac")
        .accessibilityIdentifier("variableSourceSwitch")
      Menu {
        Button("Remove Source", systemImage: "trash", role: .destructive) {
          store.send(.removeSourceButtonTapped(name: source.variable, environmentID: source.environmentID))
        }
        .disabled(!store.canEditSources)
      } label: {
        Image(systemName: "ellipsis")
          .foregroundStyle(.secondary)
          .frame(width: 20, height: 20)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("Source actions")
    }
    .padding(.bottom, AppLayout.Padding.sm)
  }

  private func iconButton(
    _ systemImage: String,
    label: LocalizedStringResource,
    tooltip: LocalizedStringResource? = nil,
    isEnabled: Bool = true,
    action: @escaping () -> Void,
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .foregroundStyle(.secondary)
        .frame(width: 20, height: 20)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!isEnabled)
    .lensTooltip(tooltip ?? label)
    .accessibilityLabel(Text(label))
  }

  private func origin(of variable: RequestVariableRecord) -> String {
    let time = Date(timeIntervalSinceReferenceDate: variable.updatedAtTimeInterval)
      .formatted(.relative(presentation: .named))
    if let host = variable.sourceHost {
      return String(localized: "From Traffic · \(host) · \(time)")
    }
    guard let request = variable.sourceRequestName else { return String(localized: "Typed in · \(time)") }
    return String(localized: "From “\(request)” · \(time)")
  }

  private static let dots = "••••••••"
  private static let questionID = "variableQuestion"
}

private struct VariableDraftRow: View {
  private enum Field {
    case name
    case value
  }

  private static let scrollID = "variableDraft"

  @Bindable var store: StoreOf<VariablesEditor>
  let draft: VariablesEditor.Draft
  let list: ScrollViewProxy
  @FocusState private var focus: Field?
  @State private var continued: Field?

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      TextField("Name", text: $store.draft.name, prompt: Text(verbatim: "token"))
        .textFieldStyle(.lensField(font: .appMono))
        .focused($focus, equals: .name)
        .accessibilityIdentifier("variableName")
      if draft.isSecret {
        SecureField("Value", text: $store.draft.value)
          .textFieldStyle(.lensField(font: .appMono))
          .focused($focus, equals: .value)
          .accessibilityIdentifier("variableValue")
      } else {
        TextField("Value", text: $store.draft.value)
          .textFieldStyle(.lensField(font: .appMono))
          .focused($focus, equals: .value)
          .accessibilityIdentifier("variableValue")
      }
      if let problem = store.draftProblem, problem != .noName {
        Text(message(for: problem))
          .font(.appCaption)
          .foregroundStyle(Color.lensTextDanger)
      }
      HStack(spacing: AppLayout.Padding.sm) {
        Toggle("Secret", isOn: $store.draft.isSecret)
          .toggleStyle(.lensCheckbox)
          .lensTooltip("Show the value as dots until you reveal it.")
        Spacer(minLength: 0)
        Button("Cancel") { store.send(.cancelDraftButtonTapped) }
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(store.deletingID == nil ? .cancelAction : nil)
        Button("Save") { store.send(.saveDraftButtonTapped) }
          .buttonStyle(.lensPrimary)
          .keyboardShortcut(store.deletingID == nil ? .defaultAction : nil)
          .disabled(store.draftProblem != nil)
          .accessibilityIdentifier("variableSave")
      }
    }
    .padding(.vertical, AppLayout.Padding.sm)
    .id(Self.scrollID)
    .background { CaretAtEnd(isFocused: focus != nil && focus == continued).accessibilityHidden(true) }
    .task { await appeared() }
    .onChange(of: focus) { focusChanged() }
  }

  private func appeared() async {
    let first: Field = draft.name.isEmpty ? .name : .value
    if draft.isTouched {
      continued = first
    }
    focus = first
    // SwiftUI: can drop a focus request while the popover comes up, so ask again.
    for _ in 0 ..< 50 {
      try? await Task.sleep(for: .milliseconds(10))
      guard focus == nil, !Task.isCancelled else { return }
      focus = first
    }
  }

  // SwiftUI: scrolling the list while the focus moves makes it forget the focus.
  private func focusChanged() {
    if focus != nil {
      list.scrollTo(Self.scrollID)
    }
  }

  private func message(for problem: VariablesEditor.DraftProblem) -> LocalizedStringKey {
    switch problem {
    case .noName: "Enter a name."
    case .invalidName: "Use letters, numbers, _, - and . in a name."
    case .nameInUse:
      draft.environmentID != nil
        ? "This environment already has a value with this name."
        : "This Space already has a variable with this name."
    }
  }
}

private struct CaretAtEnd: NSViewRepresentable {
  final class Anchor: NSView {
    var isDone = false
  }

  let isFocused: Bool

  func makeNSView(context _: Context) -> Anchor {
    Anchor()
  }

  func updateNSView(_ anchor: Anchor, context _: Context) {
    guard
      isFocused, !anchor.isDone,
      let editor = anchor.window?.firstResponder as? NSTextView, editor.isFieldEditor
    else { return }
    anchor.isDone = true
    editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
  }
}
