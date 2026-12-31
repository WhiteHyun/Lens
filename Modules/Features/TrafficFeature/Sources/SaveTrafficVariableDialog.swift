import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import LensFoundation
import ProxyEngine
import SpaceAccessClient
import SwiftUI
import ToastUI
import TooltipUI

extension TrafficVariablePick {
  @MainActor
  init(_ selection: TrafficValueSelection, in transaction: HttpTransaction) {
    self.init(
      id: UUID(),
      selection: selection,
      host: transaction.host,
      path: CapturedExchange.path(of: transaction.url),
      isSentByLens: transaction.isSentByLens,
      completedAt: transaction.completionTime?.timeIntervalSinceReferenceDate,
    )
  }
}

struct SaveTrafficVariableSheet: ViewModifier {
  @Binding var sheet: StoreOf<SaveTrafficVariable>?
  let spaceId: UUID

  func body(content: Content) -> some View {
    let store = sheet
    content
      .lensDialog(isPresented: $sheet.isPresented, onEscape: { sheet = nil }) {
        if let store {
          SaveTrafficVariableDialog(store: store) { sheet = nil }
        }
      }
      .onChange(of: sheet?.saved) { _, saved in
        guard let saved else { return }
        ToastCenter.shared.show(String(localized: "Saved as {{\(saved)}}"))
        sheet = nil
      }
      .onChange(of: spaceId) { _, _ in sheet = nil }
  }
}

struct SaveTrafficVariableDialog: View {
  @Bindable var store: StoreOf<SaveTrafficVariable>
  let onCancel: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isNameFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Save as Variable")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(ink())
        Text("Use it as {{\(store.name.isEmpty ? "name" : store.name)}} in this Space’s requests. The value stays on this Mac.")
          .font(.system(size: 13))
          .foregroundStyle(ink(0.6))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)

        nameField.padding(.top, 20)
        if !store.environments.isEmpty {
          environmentField.padding(.top, 16)
        }
        valueField.padding(.top, 16)
        if store.offersKeepUpdated {
          keepUpdated.padding(.top, 18)
        }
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
        Button("Cancel", action: onCancel)
          .lensDialogButton(role: .secondary, shortcut: .cancel)
        Button("Save") { store.send(.saveButtonTapped) }
          .lensDialogButton(role: .primary, shortcut: .return)
          .disabled(store.nameProblem != nil || store.isSaving)
          .accessibilityIdentifier("saveVariableSave")
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .lensDialogPanel(width: 460)
    .task { await store.send(.task).finish() }
    .onAppear { isNameFocused = true }
  }

  private var nameField: some View {
    VStack(alignment: .leading, spacing: 6) {
      label("Name")
      TextField("Name", text: $store.name, prompt: Text(verbatim: "token"))
        .textFieldStyle(.lensField(font: .appMono))
        .focused($isNameFocused)
        .accessibilityIdentifier("saveVariableName")
      if store.nameProblem == .invalid {
        note("Use letters, numbers, _, - and . in a name.", color: .lensTextDanger)
      } else if store.replacesValue {
        note("Replaces the current value", color: ink(0.55))
      }
    }
  }

  private var environmentField: some View {
    VStack(alignment: .leading, spacing: 6) {
      label("Environment")
      Picker("Environment", selection: $store.environmentID) {
        Text("All Environments").tag(UUID?.none)
        ForEach(store.environments) { environment in
          Text(verbatim: environment.name).tag(UUID?.some(environment.id))
        }
      }
      .labelsHidden()
      .fixedSize()
      .accessibilityIdentifier("saveVariableEnvironment")
    }
  }

  private var valueField: some View {
    VStack(alignment: .leading, spacing: 6) {
      label("Value")
      HStack(spacing: 8) {
        Text(verbatim: store.isValueShown ? store.value : Self.dots)
          .font(.appMono)
          .foregroundStyle(ink(store.isValueShown ? 1 : 0.55))
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("saveVariableValue")
        Button {
          store.isValueShown.toggle()
        } label: {
          Image(systemName: store.isValueShown ? "eye.slash" : "eye")
            .foregroundStyle(ink(0.55))
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsWindowActivationEvents(false)
        .lensTooltip(store.isValueShown ? "Hide Value" : "Show Value")
        .accessibilityLabel(store.isValueShown ? "Hide Value" : "Show Value")
      }
      .padding(.horizontal, 10)
      .frame(minHeight: 30)
      .background(ink(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      if let scheme = store.pick.scheme {
        HStack(spacing: 10) {
          Picker("Value", selection: $store.keepsTokenOnly) {
            Text("Token Only").tag(true)
            Text("Whole Value").tag(false)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .fixedSize()
          .accessibilityIdentifier("saveVariableScheme")
          if store.keepsTokenOnly {
            note("Saves the part after “\(scheme.scheme)”.", color: ink(0.55))
          }
        }
        .padding(.top, 2)
      }
    }
  }

  private var keepUpdated: some View {
    VStack(alignment: .leading, spacing: 8) {
      Toggle(isOn: $store.keepsUpdated) {
        Text("Keep updated from \(Text(verbatim: store.pick.host).font(.appMono))")
          .font(.system(size: 13))
          .foregroundStyle(ink())
      }
      .toggleStyle(.lensCheckbox)
      .accessibilityIdentifier("saveVariableKeepUpdated")

      if store.keepsUpdated {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 10) {
            Picker("Path", selection: $store.onThisPathOnly) {
              Text("Any Path").tag(false)
              Text("This Path").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("saveVariablePath")
            if store.onThisPathOnly {
              Text(verbatim: store.pick.path)
                .font(.appMonoSmall)
                .foregroundStyle(ink(0.55))
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          note("Lens saves a new value when this host’s traffic has one.", color: ink(0.55))
          if let replaced = store.replacedSource {
            note(
              "Replaces: \(Text(verbatim: replaced.host).font(.appMonoSmall)) · \(Text(verbatim: replaced.expression).font(.appMonoSmall))",
              color: ink(0.55),
            )
          }
        }
        .padding(.leading, 20)
      }
    }
  }

  private func label(_ text: LocalizedStringKey) -> some View {
    Text(text)
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(ink(0.6))
  }

  private func note(_ text: LocalizedStringKey, color: Color) -> some View {
    Text(text)
      .font(.system(size: 12))
      .foregroundStyle(color)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }

  private static let dots = "••••••••••••"
}
