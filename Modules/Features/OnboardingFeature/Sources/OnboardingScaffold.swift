import DesignTokens
import OnboardingIntroUI
import SwiftUI
import ThemeUI

public struct OnboardingCopyPage: Identifiable, Equatable {
  public init(
    id: AnyHashable,
    title: String,
    subtitle: String,
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
  }

  public let id: AnyHashable
  let title: String
  let subtitle: String

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.id == rhs.id
  }
}

public struct OnboardingScaffold<Right: View>: View {
  let copyPages: [OnboardingCopyPage]
  let activePageIndex: Int
  let rightID: AnyHashable
  @ViewBuilder let right: () -> Right

  var direction: SetupMotion.Direction = .forward

  var primaryTitle: String = .init(localized: "Next")
  var primaryEnabled = true
  var primaryHelp: String?
  var recoveryTitle: String?
  var recoveryInProgress = false
  var showsBack = true
  var showsSkip = false
  var skipTitle: String = .init(localized: "Skip for now")
  var onBack: () -> Void = {
  }

  var onPrimary: () -> Void = {
  }

  var onSkip: () -> Void = {
  }

  var onRecovery: () -> Void = {
  }

  public init(
    copyPages: [OnboardingCopyPage],
    activePageIndex: Int,
    rightID: AnyHashable,
    @ViewBuilder right: @escaping () -> Right,
    direction: SetupMotion.Direction = .forward,
    primaryTitle: String = String(localized: "Next"),
    primaryEnabled: Bool = true,
    primaryHelp: String? = nil,
    recoveryTitle: String? = nil,
    recoveryInProgress: Bool = false,
    showsBack: Bool = true,
    showsSkip: Bool = false,
    skipTitle: String = String(localized: "Skip for now"),
    onBack: @escaping () -> Void = {
    },
    onPrimary: @escaping () -> Void = {
    },
    onSkip: @escaping () -> Void = {
    },
    onRecovery: @escaping () -> Void = {
    },
  ) {
    self.copyPages = copyPages
    self.activePageIndex = activePageIndex
    self.rightID = rightID
    self.right = right
    self.direction = direction
    self.primaryTitle = primaryTitle
    self.primaryEnabled = primaryEnabled
    self.primaryHelp = primaryHelp
    self.recoveryTitle = recoveryTitle
    self.recoveryInProgress = recoveryInProgress
    self.showsBack = showsBack
    self.showsSkip = showsSkip
    self.skipTitle = skipTitle
    self.onBack = onBack
    self.onPrimary = onPrimary
    self.onSkip = onSkip
    self.onRecovery = onRecovery
  }

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  private static var ticketSize: CGSize {
    CGSize(width: 967, height: 548)
  }

  private static var leftWidth: CGFloat {
    357
  }

  private static var panelWidth: CGFloat {
    leftWidth + 2
  }

  private var deep: Color {
    if colorScheme == .dark {
      return SeedPaletteGenerator.generate(
        seedHex: theme?.accentHex ?? ThemeManager.defaultAccentHex,
        style: .dark,
      ).foregroundPrimary
    }
    return theme?.accentDeep ?? ThemeManager.deepShade(of: ThemeManager.defaultAccentHex)
  }

  public var body: some View {
    GeometryReader { geometry in
      ZStack {
        CobaltBackground(animated: !reduceMotion)
        let fit = min(
          1,
          (geometry.size.width - 48) / Self.ticketSize.width,
          (geometry.size.height - 80) / Self.ticketSize.height,
        )
        ticket
          .environment(\.onboardingTicketScale, max(fit, 0.1))
          .scaleEffect(fit)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var ticket: some View {
    ZStack(alignment: .leading) {
      HStack(spacing: 0) {
        Color.clear.frame(width: Self.panelWidth)
        ZStack {
          right()
            .id(rightID)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .default, value: rightID)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .background {
        Color.lensBackgroundLower
          .overlay((theme?.accentColor ?? .clear).opacity(0.1))
      }

      leftPanel
        .frame(width: Self.panelWidth)
        .frame(maxHeight: .infinity)
        .background(Color.lensBackgroundFloated)
        .clipShape(SetupScallopedEdge())
    }
    .frame(width: Self.ticketSize.width, height: Self.ticketSize.height)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .shadow(color: .black.opacity(0.25), radius: 17, y: 14)
  }

  private var leftPanel: some View {
    VStack(alignment: .leading, spacing: 20) {
      Button(action: onBack) {
        Label {
          Text("Back")
        } icon: {
          Image(systemName: "chevron.left")
        }
        .font(.system(size: 13, weight: .medium))
      }
      .buttonStyle(.pressable)
      .accessibilityIdentifier("setup-back")
      .foregroundStyle(deep)
      .opacity(showsBack ? 1 : 0)
      .accessibilityHidden(!showsBack)
      .disabled(!showsBack)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: showsBack)

      SetupCopy(
        page: copyPages[activePageIndex],
        direction: direction,
      )
      .allowsHitTesting(false)

      Spacer(minLength: 16)

      VStack(spacing: 12) {
        if let primaryHelp {
          Text(primaryHelp)
            .font(.system(size: 9.5))
            .lineSpacing(2)
            .foregroundStyle(Color.lensTextTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
        }

        if let recoveryTitle {
          Button(action: onRecovery) {
            HStack(spacing: 6) {
              if recoveryInProgress {
                ProgressView()
                  .controlSize(.small)
              }
              Text(recoveryTitle)
                .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(LensInk.color(scheme: colorScheme))
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
              LensInk.quietFill(hovered: false, scheme: colorScheme),
              in: RoundedRectangle(cornerRadius: 8, style: .continuous),
            )
          }
          .buttonStyle(.pressable)
          .allowsWindowActivationEvents(false)
          .disabled(recoveryInProgress)
          .transition(.opacity)
        }

        Button(action: onPrimary) {
          Text(primaryTitle)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(LensInk.panel(colorScheme))
            .contentTransition(.opacity)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(
              LensInk.primaryFill(hovered: false, scheme: colorScheme),
              in: RoundedRectangle(cornerRadius: 10, style: .continuous),
            )
        }
        .buttonStyle(SetupProgressionButtonStyle())
        .accessibilityIdentifier("setup-next")
        .disabled(!primaryEnabled)
        .opacity(primaryEnabled ? 1 : 0.5)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: primaryTitle)

        if showsSkip {
          Button(skipTitle, action: onSkip)
            .accessibilityIdentifier("setup-skip")
            .buttonStyle(.pressable)
            .allowsWindowActivationEvents(false)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(deep)
            .transition(.opacity)
        }
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: primaryHelp)
      .animation(reduceMotion ? nil : SetupMotion.description, value: recoveryTitle)
      .animation(reduceMotion ? nil : SetupMotion.description, value: showsSkip)
    }
    .padding(50)
    .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: theme?.accentHex)
  }
}

private struct SetupCopy: View {
  let page: OnboardingCopyPage
  let direction: SetupMotion.Direction
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ZStack(alignment: .topLeading) {
        Text(page.title)
          .font(.system(size: 35, weight: .bold))
          .tracking(-1.3)
          .lineSpacing(SetupMotion.titleLineSpacing)
          .foregroundStyle(Color.lensTextStrong)
          .fixedSize(horizontal: false, vertical: true)
          .id(page.id)
          .transition(SetupMotion.transition(direction, reduceMotion: reduceMotion))
      }
      .animation(reduceMotion ? nil : SetupMotion.title, value: page.id)

      ZStack(alignment: .topLeading) {
        Text(page.subtitle)
          .font(.system(size: 15))
          .tracking(-0.3)
          .lineSpacing(SetupMotion.bodyLineSpacing)
          .foregroundStyle(Color.lensTextTertiary)
          .fixedSize(horizontal: false, vertical: true)
          .id(page.id)
          .transition(SetupMotion.transition(direction, reduceMotion: reduceMotion))
      }
      .animation(reduceMotion ? nil : SetupMotion.description, value: page.id)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension EnvironmentValues {
  @Entry public var onboardingTicketScale: CGFloat = 1
}
