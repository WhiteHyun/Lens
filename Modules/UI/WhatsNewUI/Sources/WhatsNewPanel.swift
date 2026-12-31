import AlertUI
import DesignTokens
import SwiftUI

public struct WhatsNewPanel: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.openURL) private var openURL

  let release: WhatsNewRelease
  let releaseNotesURL: URL?
  let onShowMe: (WhatsNewDestination) -> Void
  let onContinue: () -> Void

  public init(
    release: WhatsNewRelease,
    releaseNotesURL: URL?,
    onShowMe: @escaping (WhatsNewDestination) -> Void,
    onContinue: @escaping () -> Void,
  ) {
    self.release = release
    self.releaseNotesURL = releaseNotesURL
    self.onShowMe = onShowMe
    self.onContinue = onContinue
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("What's New in Lens \(release.version.displayString)")
        .font(WhatsNewStyle.titleFont)
        .foregroundStyle(LensInk.color(scheme: colorScheme))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)

      VStack(alignment: .leading, spacing: WhatsNewStyle.itemSpacing) {
        ForEach(release.items) { item in
          WhatsNewItemRow(item: item, onShowMe: onShowMe)
        }
      }
      .padding(.top, WhatsNewStyle.titleToItems)

      HStack(spacing: WhatsNewStyle.buttonSpacing) {
        Spacer(minLength: 0)
        if let releaseNotesURL {
          Button("All Release Notes") {
            openURL(releaseNotesURL)
            onContinue()
          }
          .lensDialogButton(role: .secondary)
          .accessibilityIdentifier("whats-new-release-notes")
        }
        Button("Continue", action: onContinue)
          .lensDialogButton(role: .primary, shortcut: .return)
          .accessibilityIdentifier("whats-new-continue")
      }
      .padding(.top, WhatsNewStyle.itemsToButtons)
    }
    .padding(.top, WhatsNewStyle.topPadding)
    .padding(.horizontal, WhatsNewStyle.horizontalPadding)
    .padding(.bottom, WhatsNewStyle.bottomPadding)
    .lensDialogPanel(width: WhatsNewStyle.width)
    .accessibilityIdentifier("whats-new")
  }
}

private struct WhatsNewItemRow: View {
  @Environment(\.colorScheme) private var colorScheme

  let item: WhatsNewRelease.Item
  let onShowMe: (WhatsNewDestination) -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: WhatsNewStyle.symbolToText) {
      Image(systemName: item.symbol)
        .font(.system(size: AppLayout.IconSize.lg))
        .foregroundStyle(LensInk.color(0.85, scheme: colorScheme))
        .frame(width: WhatsNewStyle.symbolColumn)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: WhatsNewStyle.titleToMessage) {
        Text(item.title)
          .font(WhatsNewStyle.itemTitleFont)
          .foregroundStyle(LensInk.color(0.85, scheme: colorScheme))
        Text(item.message)
          .font(WhatsNewStyle.messageFont)
          .foregroundStyle(LensInk.color(colorScheme == .dark ? 0.8 : 1, scheme: colorScheme))
          .fixedSize(horizontal: false, vertical: true)
        if let destination = item.destination {
          Button("Show Me") { onShowMe(destination) }
            .buttonStyle(ShowMeButtonStyle())
            .allowsWindowActivationEvents(false)
            .padding(.top, WhatsNewStyle.messageToShowMe)
            .accessibilityHint(Text(item.title))
            .accessibilityIdentifier("whats-new-show-me-\(item.id)")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("whats-new-item-\(item.id)")
  }
}

private struct ShowMeButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    ShowMeLabel(configuration: configuration)
  }
}

private struct ShowMeLabel: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  let configuration: ButtonStyleConfiguration

  var body: some View {
    configuration.label
      .font(WhatsNewStyle.showMeFont)
      .foregroundStyle(LensInk.color(isHovered || configuration.isPressed ? 0.85 : 0.6, scheme: colorScheme))
      .opacity(isEnabled ? 1 : 0.42)
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
  }
}

enum WhatsNewStyle {
  static let width: CGFloat = 426
  static let topPadding: CGFloat = 30
  static let horizontalPadding: CGFloat = 24
  static let bottomPadding: CGFloat = 25
  static let titleFont: Font = .system(size: 18, weight: .semibold)
  static let buttonSpacing: CGFloat = 8
  static let itemsToButtons: CGFloat = 24

  static let titleToItems: CGFloat = 20
  static let itemSpacing: CGFloat = 16
  static let symbolColumn: CGFloat = 28
  static let symbolToText: CGFloat = 14
  static let itemTitleFont: Font = .system(size: 13, weight: .semibold)
  static let titleToMessage: CGFloat = 2
  static let messageFont: Font = .system(size: 13)
  static let messageToShowMe: CGFloat = 2
  static let showMeFont: Font = .system(size: 12, weight: .medium)
}
