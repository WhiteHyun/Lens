import LensFoundation
import MotionUI
import ProxyEngine
import SidebarUI
import SwiftUI
import TooltipUI
import WorkspaceChromeUI

struct AllTrafficTile: View {
  let label: String
  @Binding var selection: SidebarSection

  @Environment(AppState.self) private var appState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let waiting = appState.breakpointMirror.activeInterceptions.count
    SidebarTile(symbol: WorkspacePage.allTraffic.symbol, selected: selection == .allTraffic, action: tileClicked)
      .lensTooltip(verbatim: label, shortcut: WorkspacePage.allTraffic.shortcut)
      .accessibilityLabel(Text(verbatim: label))
      .accessibilityValue(waiting > 0 ? Text(BreakpointWaitingBadge.label(waiting)) : Text(verbatim: ""))
      .accessibilityActions {
        if waiting > 0 {
          Button("Open Breakpoint Queue") { appState.showBreakpointQueue() }
        }
      }
      .accessibilityIdentifier("nav-\(SidebarView.navIdentifier(.allTraffic))")
      .sidebarTileBadge {
        BreakpointWaitingBadge()
          .accessibilityHidden(true)
      }
  }

  private func tileClicked() {
    guard selection == .allTraffic else {
      selection = .allTraffic
      return
    }
    appState.closeBreakpointQueue(animation: .lensToggle.unlessReduced(reduceMotion))
    appState.pageKeyboard.giveToList()
  }
}

struct BreakpointWaitingBadge: View {
  @Environment(AppState.self) private var appState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let waiting = appState.breakpointMirror.activeInterceptions.count
    ZStack {
      if waiting > 0 {
        SidebarTileBadge(symbol: "hand.raised.fill", tint: .orange, count: waiting, action: badgeClicked)
          .lensTooltip(Self.label(waiting))
          .accessibilityLabel(Text(Self.label(waiting)))
          .accessibilityHint("Open Breakpoint Queue")
          .accessibilityIdentifier("breakpointWaitingBadge")
          .transition(.opacity)
      }
    }
    .animation(.lensToggle.unlessReduced(reduceMotion), value: waiting > 0)
  }

  static func label(_ waiting: Int) -> LocalizedStringResource {
    if waiting == 1 {
      return "1 request waiting at a breakpoint"
    }
    return "\(waiting) requests waiting at a breakpoint"
  }

  private func badgeClicked() {
    appState.showBreakpointQueue(animation: .lensToggle.unlessReduced(reduceMotion))
  }
}
