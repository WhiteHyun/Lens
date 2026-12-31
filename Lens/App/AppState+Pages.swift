import AppKit
import CommandBarFeature
import ComposableArchitecture
import WorkspaceChromeUI

extension SidebarSection {
  var page: WorkspacePage {
    switch self {
    case .allTraffic, .hostFilter, .deviceFilter: .allTraffic
    case .rules: .rules
    case .sessions: .sessions
    case .collections: .collections
    }
  }

  init(_ page: WorkspacePage) {
    switch page {
    case .allTraffic: self = .allTraffic
    case .rules: self = .rules
    case .sessions: self = .sessions
    case .collections: self = .collections
    }
  }
}

extension AppState {
  var chosenSection: SidebarSection {
    get { selectedSidebarSection }
    set {
      selectedSidebarSection = newValue
      pageKeyboard.giveToList()
    }
  }

  @discardableResult
  func goToPage(_ page: WorkspacePage) -> Bool {
    if let mainWindow, mainWindow.alphaValue == 0 {
      return true
    }
    guard !isMainWindowCovered else { return true }
    uncoverPage()
    chosenSection = SidebarSection(page)
    guard mainWindow != nil else { return false }
    bringMainWindowForward()
    return true
  }

  func uncoverPage() {
    commandBarOrigin = nil
    if commandBarStore.isPresented {
      commandBarStore.send(.dismissed)
    }
    if isManagingSpaces {
      isManagingSpaces = false
    }
    closeBreakpointQueue()
  }

  func pageCommands() -> [AppCommand] {
    WorkspacePage.allCases.map { page in
      AppCommand(command: Command(
        id: "go.\(page.name)",
        title: page.title,
        kind: .navigation,
        symbol: page.symbol,
        shortcut: page.shortcut,
        isSuggested: true,
      )) { [weak self] in self?.goToPage(page) }
    }
  }

  func searchPage(isSidebarClosed: Bool) {
    guard !isMainWindowCovered else { return }
    if selectedSidebarSection == .collections, isSidebarClosed, !pageKeyboard.isSearchInSight {
      NotificationCenter.default.post(name: .toggleWorkspaceSidebar, object: nil)
    }
    pageKeyboard.focusSearch()
  }
}
