import AppFeature
import ButtonsUI
import DesignTokens
import LensFoundation
import LensSync
import SidebarUI
import SpaceAccessClient
import SwiftUI
import TooltipUI

struct SidebarHeader<SpaceItems: View>: View {
  let window: NSWindow?
  let position: Double?
  let showsName: Bool
  let openAccount: () -> Void
  @ViewBuilder let spaceItems: SpaceItems

  @Environment(AppState.self) private var appState
  @Environment(\.openSettings) private var openSettings

  static var height: CGFloat {
    34
  }

  var body: some View {
    HStack(spacing: 0) {
      WindowTrafficLights(window: window)
        .padding(.leading, 17.5)
      WorkspaceSidebarToggle()
        .padding(.leading, 13)
      names
        .padding(.leading, SidebarMetrics.edgeInset)
        .padding(.trailing, SidebarMetrics.edgeInset)
        .opacity(showsName ? 1 : 0)
        .allowsHitTesting(showsName)
    }
    .frame(height: Self.height)
    .padding(.top, 9)
  }

  private var names: some View {
    ZStack(alignment: .leading) {
      if let position {
        ForEach(appState.spaces.enumerated(), id: \.element.id) { index, space in
          let distance = Double(index + 1) - position
          if abs(distance) < 0.5 {
            name(of: space)
              .opacity(1 - 2 * abs(distance))
              .offset(x: distance * Double(AppLayout.Padding.xl))
          }
        }
        .accessibilityHidden(true)
      } else if let space = appState.activeSpace {
        spaceMenu(space)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func spaceMenu(_ space: Space) -> some View {
    Menu {
      if appState.spaces.count > 1 {
        SpaceSwitchItems()
        Divider()
      }
      spaceItems
      Divider()
      Button("Account & Sync…", systemImage: "person.crop.circle", action: openAccount)
      Button("Settings…", systemImage: "gearshape") { openSettings() }
    } label: {
      name(of: space)
        .hoverHighlight(cornerRadius: AppLayout.CornerRadius.lg)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .lensTooltip(verbatim: [space.name, role(in: space).rolePillLabel].compactMap(\.self).joined(separator: " · "))
    .accessibilityLabel(Text(verbatim: "\(space.name), \(role(in: space).accessibilityDescription)"))
    .accessibilityIdentifier("sidebarContextChip")
  }

  private func name(of space: Space) -> some View {
    let role = role(in: space).rolePillLabel
    return HStack(spacing: AppLayout.Padding.xs) {
      SidebarTitle(space.name)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(SidebarInk.title)
        .frame(minWidth: role == nil ? 0 : 28, alignment: .leading)
      if let role {
        Text(role)
          .font(.appCaption)
          .foregroundStyle(SidebarInk.quiet)
          .lineLimit(1)
          .layoutPriority(1)
      }
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: 28)
    .contentShape(Rectangle())
  }

  private func role(in space: Space) -> SpaceRolePresentation {
    SpaceRolePresentation(access: appState.spaceAccess(for: space.id))
  }
}

struct SidebarAccountNotice: View {
  let openAccount: () -> Void
  @Environment(AuthSessionStore.self) private var authSessionStore: AuthSessionStore?
  @Environment(PersonalSyncManager.self) private var syncManager: PersonalSyncManager?

  private struct Notice: Identifiable {
    let id: String
    let text: String
    let symbol: String
    let tint: Color
  }

  var body: some View {
    let notices = [account, iCloud].compactMap(\.self)
    if !notices.isEmpty {
      VStack(spacing: 0) {
        ForEach(notices) { notice in
          Button(action: openAccount) {
            HStack(spacing: AppLayout.Padding.sm) {
              Image(systemName: notice.symbol)
                .font(.system(size: 12))
                .foregroundStyle(notice.tint)
                .frame(width: SidebarMetrics.markWidth)
              Text(verbatim: notice.text)
                .font(.appCaption)
                .foregroundStyle(SidebarInk.row)
                .lineLimit(1)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, AppLayout.Padding.sm)
            .frame(height: 24)
            .contentShape(Rectangle())
          }
          .buttonStyle(.sidebarRow)
          .sidebarRow(depth: 0, selected: false)
          .lensTooltip("Account & Sync")
          .accessibilityIdentifier("sidebarAccount-\(notice.id)")
        }
      }
      .padding(.horizontal, SidebarMetrics.edgeInset)
      .padding(.top, AppLayout.Padding.xs)
    }
  }

  private var account: Notice? {
    let state: (label: String, symbol: String, tint: Color)? =
      switch authSessionStore?.state {
      case .offline:
        (String(localized: "Offline"), "wifi.slash", .orange)
      case .failed:
        (String(localized: "Signed out"), "person.crop.circle", SidebarInk.quiet)
      case .authenticated, .restoring, .signedOut, .requestingEmailOTP, .awaitingEmailOTP, .verifyingEmailOTP, nil:
        nil
      }
    return state.map {
      Notice(id: "lens", text: String(localized: "Lens Account · \($0.label)"), symbol: $0.symbol, tint: $0.tint)
    }
  }

  private var iCloud: Notice? {
    let tint: Color? =
      switch syncManager?.accountStatus {
      case .temporarilyUnavailable, .couldNotDetermine: .orange
      case .restricted, .failed: .red
      default: nil
      }
    return tint.map {
      Notice(
        id: "iCloud",
        text: String(localized: "iCloud · \(String(localized: "Unavailable"))"),
        symbol: "icloud",
        tint: $0,
      )
    }
  }
}
