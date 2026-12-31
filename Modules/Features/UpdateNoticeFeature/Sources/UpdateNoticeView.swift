import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import MotionUI
import SwiftUI
import UpdaterClient

public struct UpdateNoticeView: View {
  @Bindable var store: StoreOf<UpdateNotice>
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(store: StoreOf<UpdateNotice>) {
    self.store = store
  }

  public var body: some View {
    Group {
      if let update = store.update {
        notice(update)
          .onHover { store.send(.expansionChanged($0), animation: animation) }
          .transition(.opacity)
      }
    }
    .lensAlert(
      isPresented: $store.confirmsStoppingRecording,
      title: "Stop Recording and Update?",
      message: {
        "Lens is recording a session. Updating restarts Lens, so the recording stops and is saved to Sessions first."
      },
      primaryTitle: "Stop and Update",
      cancelTitle: "Cancel",
      onPrimary: { store.send(.stopRecordingConfirmed) },
    )
  }

  private var animation: Animation? {
    Animation.lensToggle.unlessReduced(reduceMotion)
  }

  @ViewBuilder
  private func notice(_ update: AvailableUpdate) -> some View {
    if store.isExpanded {
      card(update)
    } else {
      pill(update)
    }
  }

  private func pill(_ update: AvailableUpdate) -> some View {
    Button {
      store.send(.expansionChanged(true), animation: animation)
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "arrow.down.circle")
        Text("Lens \(update.version) Available")
          .lineLimit(1)
      }
      .font(.appCaption.weight(.medium))
      .foregroundStyle(LensInk.color(0.75, scheme: colorScheme))
      .frame(maxWidth: .infinity, minHeight: 28)
      .background(LensInk.color(0.07, scheme: colorScheme), in: Self.pillShape)
      .contentShape(Self.pillShape)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("updateNotice-pill")
  }

  private func card(_ update: AvailableUpdate) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
        Text("New Lens Version Available")
          .font(.appBody.weight(.semibold))
          .foregroundStyle(LensInk.color(scheme: colorScheme))
        Text(
          update.isReadyToInstall
            ? "\(update.version) is downloaded and ready."
            : "Version \(update.version)"
        )
        .font(.appCaption)
        .foregroundStyle(LensInk.color(0.6, scheme: colorScheme))
      }

      Toggle("Automatic Updates", isOn: $store.updatesAutomatically.sending(\.automaticUpdatesToggled))
        .font(.appCaption)
        .foregroundStyle(LensInk.color(scheme: colorScheme))
        .toggleStyle(UpdateNoticeSwitchStyle())

      Button {
        store.send(.installButtonTapped)
      } label: {
        Text(update.isReadyToInstall ? "Restart and Update" : "Update…")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.lensPrimary)
      .accessibilityIdentifier("updateNotice-install")
    }
    .allowsWindowActivationEvents(false)
    .padding(AppLayout.Padding.md)
    .background(LensInk.panel(colorScheme), in: Self.cardShape)
    .overlay { Self.cardShape.strokeBorder(LensInk.color(0.1, scheme: colorScheme), lineWidth: 1) }
    .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("updateNotice-card")
  }

  private static let pillShape: RoundedRectangle = .init(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
  private static let cardShape: RoundedRectangle = .init(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous)
}

private struct UpdateNoticeSwitchStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      configuration.label
      Spacer(minLength: AppLayout.Padding.sm)
      Toggle(configuration)
        .labelsHidden()
        .toggleStyle(.lensSwitch)
        .controlSize(.mini)
    }
  }
}
