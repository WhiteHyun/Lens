import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import SwiftUI
import TooltipUI

public struct EnvironmentMenuButton: View {
  @Bindable var store: StoreOf<EnvironmentMenu>

  public init(store: StoreOf<EnvironmentMenu>) {
    self.store = store
  }

  public var body: some View {
    Menu {
      Picker("Environment", selection: $store.selectedID) {
        Text("No Environment").tag(UUID?.none)
        ForEach(store.environments) { environment in
          Text(verbatim: environment.name).tag(UUID?.some(environment.id))
        }
      }
      .pickerStyle(.inline)
      .labelsHidden()
      if let selected = store.selected {
        Divider()
        Toggle("Ask Before Sending Changes to \(selected.name)", isOn: $store.asksBeforeSending)
      }
      if store.canEdit {
        Divider()
        Button("New Environment…") { store.send(.newEnvironmentButtonTapped) }
        Button("Manage Environments…") { store.send(.manageButtonTapped) }
      }
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        if let selected = store.selected {
          Text(verbatim: selected.name)
        } else {
          Text("No Environment").foregroundStyle(.secondary)
        }
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .lineLimit(1)
      .truncationMode(.tail)
      .cappedWidth(160)
    }
    .menuStyle(.button)
    .buttonStyle(.lensQuiet)
    .menuIndicator(.hidden)
    .fixedSize(horizontal: false, vertical: true)
    .lensTooltip("The environment this Space’s requests are sent with")
    .accessibilityLabel("Environment")
    .accessibilityValue(store.selected.map { Text(verbatim: $0.name) } ?? Text("No Environment"))
    .accessibilityIdentifier("environmentMenu")
  }
}

extension View {
  public func environmentMenu(_ store: StoreOf<EnvironmentMenu>) -> some View {
    modifier(EnvironmentMenuPlace(store: store))
  }
}

private struct EnvironmentMenuPlace: ViewModifier {
  @Bindable var store: StoreOf<EnvironmentMenu>

  func body(content: Content) -> some View {
    content
      .lensDialog(isPresented: $store.isDialogPresented, onEscape: { store.send(.escapePressed) }) {
        EnvironmentDialog(store: store)
      }
      .task(id: store.spaceId) { await store.send(.task).finish() }
  }
}

struct EnvironmentDialog: View {
  @Bindable var store: StoreOf<EnvironmentMenu>

  var body: some View {
    if store.isManaging {
      ManageEnvironmentsPanel(store: store)
    } else if store.draft != nil {
      NewEnvironmentPanel(store: store)
    }
  }
}

private struct NewEnvironmentPanel: View {
  @Bindable var store: StoreOf<EnvironmentMenu>

  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isNameFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Text("New Environment")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(ink())
        Text(
          "A set of values for this Space’s variables, such as Dev or Prod. The name syncs with the Space. Values stay on this Mac."
        )
        .font(.system(size: 13))
        .foregroundStyle(ink(0.6))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)

        VStack(alignment: .leading, spacing: 6) {
          Text("Name")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink(0.6))
          TextField("Name", text: $store.draft.name, prompt: Text(verbatim: "Dev"))
            .textFieldStyle(.lensField)
            .focused($isNameFocused)
            .onSubmit { store.send(.saveNameButtonTapped) }
            .accessibilityIdentifier("environmentName")
          if let problem = store.nameProblem, problem != .empty {
            Text(problem.message)
              .font(.system(size: 12))
              .foregroundStyle(Color.lensTextDanger)
          }
        }
        .padding(.top, 20)
      }
      .padding(.top, 26)
      .padding(.horizontal, 24)
      .padding(.bottom, 20)

      Rectangle()
        .fill(ink(0.08))
        .frame(height: 1)

      HStack(spacing: 8) {
        if let failure = store.failure {
          Text(failure)
            .font(.system(size: 12))
            .foregroundStyle(Color.lensTextDanger)
            .lineLimit(2)
        }
        Spacer(minLength: 12)
        Button("Cancel") { store.send(.cancelNameButtonTapped) }
          .lensDialogButton(role: .secondary, shortcut: .cancel)
        Button("Create") { store.send(.saveNameButtonTapped) }
          .lensDialogButton(role: .primary, shortcut: .return)
          .disabled(store.nameProblem != nil || store.isSaving)
          .accessibilityIdentifier("environmentCreate")
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .lensDialogPanel(width: 426)
    .onAppear { isNameFocused = true }
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}

private struct ManageEnvironmentsPanel: View {
  @Bindable var store: StoreOf<EnvironmentMenu>

  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isNameFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Environments")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(ink())
        Text("Names sync with the Space. Values stay on this Mac.")
          .font(.system(size: 13))
          .foregroundStyle(ink(0.6))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)

        list.padding(.top, 16)
      }
      .padding(.top, 26)
      .padding(.horizontal, 24)
      .padding(.bottom, 16)

      Rectangle()
        .fill(ink(0.08))
        .frame(height: 1)

      HStack(spacing: 8) {
        if let failure = store.failure {
          Text(failure)
            .font(.system(size: 12))
            .foregroundStyle(Color.lensTextDanger)
            .lineLimit(2)
        } else if store.draft == nil, store.deletingID == nil {
          Button("New Environment", systemImage: "plus") { store.send(.newEnvironmentButtonTapped) }
            .buttonStyle(.lensQuiet)
            .accessibilityIdentifier("environmentsNew")
        }
        Spacer(minLength: 12)
        Button("Done") { store.send(.doneButtonTapped) }
          .lensDialogButton(role: .primary, shortcut: isIdle ? .return : .none)
          .accessibilityIdentifier("environmentsDone")
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .lensDialogPanel(width: 460)
    .onChange(of: store.draft?.id) { _, id in isNameFocused = id != nil }
  }

  private var isIdle: Bool {
    store.draft == nil && store.deletingID == nil
  }

  @ViewBuilder
  private var list: some View {
    if store.environments.isEmpty, store.draft == nil {
      Text("No environments yet. Make one for each server you send to, such as Dev and Prod.")
        .font(.system(size: 13))
        .foregroundStyle(ink(0.55))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
        .accessibilityIdentifier("environmentsEmpty")
    } else {
      ScrollView {
        VStack(spacing: 0) {
          ForEach(store.environments) { environment in
            if environment.id != store.environments.first?.id {
              rule
            }
            if environment.id == store.deletingID {
              deleteRow(environment)
            } else if let draft = store.draft, draft.id == environment.id {
              nameRow(isNew: draft.isNew)
            } else {
              row(environment)
            }
          }
          if let draft = store.draft, draft.isNew {
            if !store.environments.isEmpty {
              rule
            }
            nameRow(isNew: true)
          }
        }
      }
      .frame(maxHeight: 280)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var rule: some View {
    Rectangle()
      .fill(ink(0.08))
      .frame(height: 1)
  }

  private func row(_ environment: EnvironmentMenu.Listed) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: environment.name)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(ink())
        .lineLimit(1)
        .truncationMode(.tail)
      if environment.id == store.selectedID {
        Image(systemName: "checkmark")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(ink(0.55))
          .accessibilityLabel("Selected")
      }
      Spacer(minLength: 8)
      Text(Self.valueCount(environment.valueCount))
        .font(.system(size: 12))
        .foregroundStyle(ink(0.55))
      iconButton("pencil", label: "Rename") { store.send(.renameButtonTapped(id: environment.id)) }
      iconButton("trash", label: "Delete") { store.send(.deleteButtonTapped(id: environment.id)) }
    }
    .frame(minHeight: 40)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("environmentRow")
  }

  private func nameRow(isNew: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        TextField("Name", text: $store.draft.name, prompt: Text(verbatim: "Dev"))
          .textFieldStyle(.lensField)
          .focused($isNameFocused)
          .onSubmit { store.send(.saveNameButtonTapped) }
          .accessibilityIdentifier("environmentName")
        Button("Cancel") { store.send(.cancelNameButtonTapped) }
          .buttonStyle(.lensQuiet)
        Button(isNew ? "Add" : "Save") { store.send(.saveNameButtonTapped) }
          .buttonStyle(.lensPrimary)
          .disabled(store.nameProblem != nil || store.isSaving)
          .accessibilityIdentifier("environmentNameSave")
      }
      if let problem = store.nameProblem, problem != .empty {
        Text(problem.message)
          .font(.system(size: 12))
          .foregroundStyle(Color.lensTextDanger)
      }
    }
    .padding(.vertical, 6)
    .onAppear { isNameFocused = true }
  }

  private func deleteRow(_ environment: EnvironmentMenu.Listed) -> some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Delete Environment “\(environment.name)”?")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(ink())
          .lineLimit(1)
          .truncationMode(.middle)
        if environment.valueCount > 0 {
          Text(Self.deletedValues(environment.valueCount))
            .font(.system(size: 12))
            .foregroundStyle(ink(0.55))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 8)
      Button("Cancel") { store.send(.deleteCancelled) }
        .buttonStyle(.lensQuiet)
      Button("Delete") { store.send(.deleteConfirmed) }
        .buttonStyle(.lensDanger)
        .disabled(store.isSaving)
        .accessibilityIdentifier("environmentDeleteConfirm")
    }
    .frame(minHeight: 40)
    .padding(.vertical, 4)
  }

  private func iconButton(
    _ systemImage: String,
    label: LocalizedStringResource,
    action: @escaping () -> Void,
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .foregroundStyle(ink(0.55))
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .allowsWindowActivationEvents(false)
    .lensTooltip(label)
    .accessibilityLabel(Text(label))
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }

  private static func valueCount(_ count: Int) -> String {
    switch count {
    case 0: String(localized: "No values")
    case 1: String(localized: "1 value")
    default: String(localized: "\(count) values")
    }
  }

  private static func deletedValues(_ count: Int) -> String {
    count == 1
      ? String(localized: "Its value on this Mac is deleted with it.")
      : String(localized: "Its \(count) values on this Mac are deleted with it.")
  }
}

extension EnvironmentMenu.NameProblem {
  var message: LocalizedStringKey {
    switch self {
    case .empty: "Enter a name."
    case .tooLong: "Use \(RequestEnvironmentStore.maxNameLength) characters or fewer."
    case .inUse: "This Space already has an environment with this name."
    }
  }
}
