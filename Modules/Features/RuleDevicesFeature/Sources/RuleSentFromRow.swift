import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import RuleEditorUI
import SwiftUI
import TooltipUI

public struct RuleSentFromRow: View {
  @Bindable private var store: StoreOf<RuleSentFrom>
  private let isDisabled: Bool

  public init(store: StoreOf<RuleSentFrom>, isDisabled: Bool) {
    self.store = store
    self.isDisabled = isDisabled
  }

  public var body: some View {
    Group {
      if let folder = store.folder {
        VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
          HStack(spacing: AppLayout.Padding.sm) {
            Text("Sent From").font(.appCaption)
            devices
            Text("Set by the folder “\(folder.name)”")
              .font(.appCaption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
            Spacer(minLength: AppLayout.Padding.sm)
            Button("Change Folder Devices") { store.send(.chooseTapped) }
              .buttonStyle(.lensQuiet)
              .allowsWindowActivationEvents(false)
              .disabled(isDisabled || !store.canChoose)
              .modifier(RuleDeviceList(store: store))
              .accessibilityIdentifier("rule-folder-devices")
          }
          if store.needsChoice {
            note
          }
        }
      } else {
        HStack(spacing: AppLayout.Padding.sm) {
          Text("Sent From").font(.appCaption)
          Button { store.send(.chooseTapped) } label: {
            HStack(spacing: AppLayout.Padding.xs) {
              devices
              Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 11, weight: .medium))
            }
          }
          .allowsWindowActivationEvents(false)
          .disabled(isDisabled || !store.canChoose)
          .modifier(RuleDeviceList(store: store))
          .accessibilityLabel("Sent From")
          .accessibilityValue(Text(verbatim: store.title))
          .accessibilityIdentifier("rule-devices")
          .layoutPriority(1)
          note
        }
      }
    }
    .task { await store.send(.task).finish() }
  }

  @ViewBuilder
  private var note: some View {
    if store.needsChoice {
      Label(
        "The devices chosen for it aren’t on this Mac, so it applies to nothing until you choose again.",
        systemImage: "exclamationmark.triangle",
      )
      .font(.appCaption)
      .foregroundStyle(Color.lensTextWarning)
      .fixedSize(horizontal: false, vertical: true)
    } else if store.applied != nil {
      Text("Requests from other devices go to the next matching rule or to the server.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var devices: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      if let device = store.applied?.first, !store.needsChoice {
        Image(systemName: device.symbolName)
          .foregroundStyle(.secondary)
      }
      Text(verbatim: store.title)
        .lineLimit(1)
    }
    .lensTooltip(verbatim: store.tooltip)
  }
}

private struct RuleDeviceList: ViewModifier {
  @Bindable var store: StoreOf<RuleSentFrom>

  func body(content: Content) -> some View {
    content.popover(item: $store.scope(state: \.picker, action: \.picker), arrowEdge: .bottom) {
      RuleDevicePickerView(store: $0)
    }
  }
}

extension RuleSentFrom.State {
  public var title: String {
    guard let applied else { return String(localized: "Any Device") }
    return needsChoice ? String(localized: "Choose a Device") : applied.map(choices.current).summary
  }

  public var whenDevices: RuleWhenDevices? {
    applied.map { RuleWhenDevices(ids: Set($0.map(\.id)), title: title) }
  }

  var tooltip: String {
    guard let applied, !needsChoice else { return title }
    return applied.map { choices.current($0).fullName }.joined(separator: "\n")
  }
}
