import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI

public struct RuleDevicePickerView: View {
  @Bindable private var store: StoreOf<RuleDevicePicker>

  public init(store: StoreOf<RuleDevicePicker>) {
    self.store = store
  }

  public var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Toggle(isOn: $store.isAnyDevice) {
          Text("Any Device").frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
        }
        .toggleStyle(.lensCheckbox)
        .disabled(store.keepsLimit)
        .accessibilityIdentifier("rule-any-device")
        Divider().padding(.vertical, AppLayout.Padding.xs)

        if !store.runningSimulators.isEmpty {
          section("Running Simulators", store.runningSimulators)
        }
        if !store.remoteDevices.isEmpty {
          section("Physical Devices", store.remoteDevices)
        }
        if store.choices.hasLoaded, store.runningSimulators.isEmpty, store.remoteDevices.isEmpty {
          Text("Start a simulator, or send a request from a device, to see it here.")
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, AppLayout.Padding.sm)
        }
        if !store.choices.shutdown.isEmpty {
          shutdownDisclosure
          if store.showsShutdown {
            rows(store.choices.shutdown)
          }
        }
      }
      .padding(AppLayout.Padding.md)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(width: 300)
    .frame(maxHeight: 420)
    .fixedSize(horizontal: false, vertical: true)
    .task { await store.send(.task).finish() }
  }

  private static let rowHeight: CGFloat = 28

  @ViewBuilder
  private func section(_ title: LocalizedStringKey, _ devices: [RuleDevice]) -> some View {
    Text(title)
      .font(.appCaption.weight(.medium))
      .foregroundStyle(.tertiary)
      .frame(minHeight: Self.rowHeight)
      .accessibilityAddTraits(.isHeader)
    rows(devices)
  }

  private func rows(_ devices: [RuleDevice]) -> some View {
    ForEach(devices) { device in
      Toggle(isOn: $store[isChosen: device]) {
        HStack(spacing: AppLayout.Padding.sm) {
          Image(systemName: device.symbolName)
            .foregroundStyle(.secondary)
            .frame(width: AppLayout.IconSize.md)
          Text(verbatim: device.name)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: AppLayout.Padding.sm)
          if let detail = device.detail {
            Text(verbatim: detail)
              .font(.appCaption)
              .foregroundStyle(.secondary)
              .monospacedDigit()
              .fixedSize()
          }
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowHeight)
        .contentShape(Rectangle())
      }
      .toggleStyle(.lensCheckbox)
    }
  }

  private var shutdownDisclosure: some View {
    Button { store.send(.shutdownDisclosureTapped) } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        Image(systemName: "chevron.right")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
          .rotationEffect(.degrees(store.showsShutdown ? 90 : 0))
          .frame(width: AppLayout.IconSize.sm)
        Text("Simulators That Aren’t Running")
        Text(store.choices.shutdown.count, format: .number)
          .font(.appCaption)
          .foregroundStyle(.tertiary)
          .monospacedDigit()
        Spacer(minLength: 0)
      }
      .frame(minHeight: Self.rowHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(store.showsShutdown ? "Expanded" : "Collapsed")
    .accessibilityIdentifier("rule-shutdown-simulators")
  }
}
