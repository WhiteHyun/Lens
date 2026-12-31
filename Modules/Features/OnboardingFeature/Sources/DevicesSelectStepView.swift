import AppKit
import DesignTokens
import LensFoundation
import OnboardingIntroUI
import SwiftUI
import ThemeUI

public enum OnboardingDeviceKind: String, CaseIterable, Identifiable, Sendable {
  case iosSimulator
  case iosPhysical
  case androidEmulator
  case androidPhysical

  public var id: String {
    rawValue
  }

  public var displayName: String {
    switch self {
    case .iosSimulator: String(localized: "iOS Simulator")
    case .iosPhysical: String(localized: "iOS Physical Device")
    case .androidEmulator: String(localized: "Android Emulator")
    case .androidPhysical: String(localized: "Android Physical Device")
    }
  }

  public var setupReadinessTarget: SetupReadiness.Target {
    switch self {
    case .iosSimulator: .iOSSimulator
    case .iosPhysical: .iOSPhysicalDevice
    case .androidEmulator: .androidEmulator
    case .androidPhysical: .androidPhysicalDevice
    }
  }
}

public struct DevicesSelectStepContent: View {
  public init(
    selection: Binding<OnboardingDeviceKind>
  ) {
    _selection = selection
  }

  @Binding var selection: OnboardingDeviceKind
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  public var body: some View {
    VStack(spacing: 13) {
      ForEach(OnboardingDeviceKind.allCases) { kind in
        DeviceRow(kind: kind, isSelected: selection == kind) {
          guard selection != kind else { return }
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
          withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.75)) {
            selection = kind
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct DeviceRow: View {
  let kind: OnboardingDeviceKind
  let isSelected: Bool
  let select: () -> Void

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @State private var hovering = false

  var body: some View {
    Button(action: select) {
      HStack(spacing: 0) {
        radio
        glyph
          .padding(.leading, 13)
        Text(kind.displayName)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(titleInk)
          .padding(.leading, 17)
        Spacer(minLength: 0)
      }
      .padding(.leading, 18)
      .frame(width: 414, height: 54)
      .background(rowFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(borderColor, lineWidth: isSelected ? 2 : 1)
      }
      .shadow(
        color: .black.opacity(isSelected ? 0.1 : (hovering ? 0.07 : 0.04)),
        radius: isSelected ? 9 : (hovering ? 6 : 3),
        y: isSelected ? 3 : (hovering ? 2 : 1),
      )
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .onHover { hovering = $0 }
      .animation(.easeOut(duration: 0.16), value: hovering)
      .animation(.spring(response: 0.32, dampingFraction: 0.75), value: isSelected)
    }
    .buttonStyle(.pressable(hover: 1.01, press: 0.99))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var radio: some View {
    ZStack {
      Circle()
        .strokeBorder(isSelected ? deep : ringInk, lineWidth: 1.6)
      if isSelected {
        Circle()
          .fill(deep)
          .frame(width: 9, height: 9)
          .transition(.scale.combined(with: .opacity))
      }
    }
    .frame(width: 19, height: 19)
  }

  private var glyph: some View {
    ZStack(alignment: .topLeading) {
      let ink = isSelected ? deep : iconInk
      switch kind {
      case .iosSimulator:
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .strokeBorder(ink, lineWidth: 1.6)
          .frame(width: 18, height: 14)
          .offset(y: 2)
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(ink.opacity(0.35))
          .frame(width: 18, height: 4.5)
          .offset(y: 2)

      case .iosPhysical:
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .strokeBorder(ink, lineWidth: 1.6)
          .frame(width: 11, height: 18)
          .offset(x: 4)
        RoundedRectangle(cornerRadius: 1)
          .fill(ink)
          .frame(width: 3, height: 1.4)
          .offset(x: 8, y: 14.5)

      case .androidEmulator:
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
          .strokeBorder(ink, lineWidth: 1.6)
          .frame(width: 18, height: 12)
          .offset(y: 1)
        RoundedRectangle(cornerRadius: 1)
          .fill(ink)
          .frame(width: 6, height: 1.6)
          .offset(x: 6, y: 14)

      case .androidPhysical:
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
          .strokeBorder(ink, lineWidth: 1.6)
          .frame(width: 10, height: 18)
          .offset(x: 4.5)
        RoundedRectangle(cornerRadius: 1)
          .fill(ink)
          .frame(width: 4, height: 1.2)
          .offset(x: 7.5, y: 2.5)
      }
    }
    .frame(width: 18, height: 18, alignment: .topLeading)
  }

  private var deep: Color {
    theme?.accentDeep ?? ThemeManager.deepShade(of: ThemeManager.defaultAccentHex)
  }

  private var isDark: Bool {
    colorScheme == .dark
  }

  private var ink: Color {
    Color(appHex: "#1B1B22") ?? .black
  }

  private var rowFill: Color {
    isDark ? (Color(appHex: "#1E1E21") ?? .black) : .white
  }

  private var titleInk: Color {
    isDark ? (Color(appHex: "#F2F2F4") ?? .white) : ink
  }

  private var iconInk: Color {
    isDark ? .white.opacity(0.55) : (Color(appHex: "#6B6B74") ?? .gray)
  }

  private var ringInk: Color {
    isDark ? .white.opacity(0.28) : ink.opacity(0.22)
  }

  private var borderColor: Color {
    if isSelected {
      deep
    } else if hovering {
      isDark ? .white.opacity(0.16) : ink.opacity(0.13)
    } else {
      isDark ? .white.opacity(0.08) : ink.opacity(0.06)
    }
  }
}
