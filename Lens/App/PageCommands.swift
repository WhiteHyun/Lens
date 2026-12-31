import AlertUI
import AppFeature
import AppKit
import BreakpointQueueFeature
import ComposableArchitecture
import SwiftUI
import TrafficFeature
import TransactionDetailUI
import WorkspaceChromeUI

struct PageCommands: Commands {
  let appState: AppState
  @Environment(\.openWindow) private var openWindow
  @FocusedValue(\.isWorkspaceSidebarCollapsed) private var isSidebarCollapsed
  private let bodies: BodyFinder = .shared

  var body: some Commands {
    CommandMenu("Go") {
      Button(backTitle) { stepMenuItemSelected(appState.backMenuItemSelected) }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(appState.titleBehind == nil || isSidebarCollapsed == nil)
      Button(forwardTitle) { stepMenuItemSelected(appState.forwardMenuItemSelected) }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(appState.titleAhead == nil || isSidebarCollapsed == nil)
      Divider()
      ForEach(WorkspacePage.allCases) { page in
        Button { pageChosen(page) } label: { Text(page.title) }
          .keyboardShortcut(page.key, modifiers: .command)
      }
    }

    CommandGroup(after: .pasteboard) {
      Divider()
      Button("Find…") { findMenuItemSelected() }
        .keyboardShortcut("f", modifiers: .command)
        .disabled(!canSearchSettings && !canFindInBody && !(canSearchPage && isTrafficListInFront))
      Button("Find Next") { inBody { bodies.findNext() } }
        .keyboardShortcut("g", modifiers: .command)
        .disabled(!bodies.canStep || isPageCovered)
      Button("Find Previous") { inBody { bodies.findPrevious() } }
        .keyboardShortcut("g", modifiers: [.command, .shift])
        .disabled(!bodies.canStep || isPageCovered)
      Button("Search This Page") { searchMenuItemSelected() }
        .keyboardShortcut("f", modifiers: [.command, .option])
        .disabled(!canSearchPage)
    }
  }

  private var isPageCovered: Bool {
    isSidebarCollapsed != nil && appState.isManagingSpaces
  }

  private var canSearchSettings: Bool {
    appState.settingsKeyboard.isInFront && appState.settingsKeyboard.canSearch
  }

  private var canFindInBody: Bool {
    bodies.canFind && !isPageCovered
  }

  private var canSearchPage: Bool {
    isSidebarCollapsed != nil && !isPageCovered && appState.pageKeyboard.canSearch
  }

  private var isTrafficListInFront: Bool {
    let traffic = appState.appStore.traffic
    let isTraffic = appState.selectedSidebarSection.trafficPage != nil || appState.isSessionInFront
    return isTraffic && (!traffic.isDockOpen || traffic.queue.isPresented)
  }

  private var backTitle: LocalizedStringKey {
    appState.titleBehind.map { "Back to \($0)" } ?? "Back"
  }

  private var forwardTitle: LocalizedStringKey {
    appState.titleAhead.map { "Forward to \($0)" } ?? "Forward"
  }

  private func stepMenuItemSelected(_ step: () -> Void) {
    if !appState.isKeyHeldDown {
      step()
    }
  }

  private func pageChosen(_ page: WorkspacePage) {
    if !appState.goToPage(page) {
      openWindow(id: "lens-main")
    }
  }

  private func findMenuItemSelected() {
    if canSearchSettings {
      appState.searchSettings()
    } else if canFindInBody {
      inBody { bodies.find() }
    } else {
      searchMenuItemSelected()
    }
  }

  private func searchMenuItemSelected() {
    appState.searchPage(isSidebarClosed: isSidebarCollapsed == true)
  }

  private func inBody(_ action: () -> Void) {
    if let window = NSApp.keyWindow, !LensDialogPresence.isPresenting(in: window) {
      action()
    }
  }
}
