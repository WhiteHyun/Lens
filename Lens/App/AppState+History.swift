import AppFeature
import AppKit
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import RequestWindowFeature
import RulesFeature
import SessionsFeature
import SwiftUI
import TrafficFeature
import TransactionDetailUI
import WorkspaceChromeUI

enum HistoryPlace: Equatable {
  case traffic(SidebarSection, TrafficFilter, TrafficPlace?)
  case rules(UUID?)
  case sessions(UUID?)
  case session(SessionPlace)
  case collections(CollectionsSelection?)

  var title: String {
    switch self {
    case let .traffic(section, _, _): section.title
    case .rules: SidebarSection.rules.title
    case .sessions: SidebarSection.sessions.title
    case let .session(session): session.name
    case .collections: SidebarSection.collections.title
    }
  }
}

struct SessionPlace: Equatable {
  let runID: UUID
  let name: String
  var selection: TrafficSelection
  var sort: TrafficSort
  var filter: TrafficFilter
  var topRowID: UUID?
  var hidden: TrafficSelection?
}

extension SidebarSection {
  var title: String {
    switch self {
    case .allTraffic: String(localized: "Traffic")

    case let .hostFilter(host): TrafficTransactionRow.hostLabel(host)

    case let .deviceFilter(device, app, host):
      host.map { TrafficTransactionRow.hostLabel($0) }
        ?? app.map { TrafficClientApp.name(readFromID: $0) }
        ?? TrafficClient(id: device).localizedDescription()

    case .sessions: String(localized: "Sessions")

    case .collections: String(localized: "Collections")

    case .rules: String(localized: "Rules")
    }
  }
}

extension AppState {
  var placeBehind: HistoryPlace? {
    pageHistories[activeSpaceId]?.back.last
  }

  var placeAhead: HistoryPlace? {
    pageHistories[activeSpaceId]?.forward.last
  }

  private var chatTakesSteps: Bool {
    trafficChat.isPresented && trafficChat.hasKeyboard && trafficChat.hasSteps
  }

  var titleBehind: String? {
    chatTakesSteps ? trafficChat.titleBehind : placeBehind?.title
  }

  var titleAhead: String? {
    chatTakesSteps ? trafficChat.titleAhead : placeAhead?.title
  }

  func backMenuItemSelected() {
    if chatTakesSteps {
      trafficChat.goBack()
    } else {
      goBack()
    }
  }

  func forwardMenuItemSelected() {
    if chatTakesSteps {
      trafficChat.goForward()
    } else {
      goForward()
    }
  }

  func goBack() {
    retrace { $0.goBack(from: $1) }
  }

  func goForward() {
    retrace { $0.goForward(from: $1) }
  }

  func mouseButtonPressed(_ button: Int, in window: NSWindow?) -> Bool {
    guard let window, window === mainWindow else { return false }
    let isChats = trafficChat.isPresented && trafficChat.isUnderPointer && trafficChat.hasSteps
    switch button {
    case 3: isChats ? trafficChat.goBack() : goBack()
    case 4: isChats ? trafficChat.goForward() : goForward()
    default: return false
    }
    return true
  }

  func historyCommands() -> [AppCommand] {
    var commands = [AppCommand]()
    if let place = placeBehind {
      commands.append(AppCommand(command: Command(
        id: "go.back",
        title: "Back to \(place.title)",
        kind: .navigation,
        symbol: "chevron.left",
        shortcut: "⌘[",
        keywords: ["previous", "return", "history"],
      )) { [weak self] in self?.goBack() })
    }
    if let place = placeAhead {
      commands.append(AppCommand(command: Command(
        id: "go.forward",
        title: "Forward to \(place.title)",
        kind: .navigation,
        symbol: "chevron.right",
        shortcut: "⌘]",
        keywords: ["next", "history"],
      )) { [weak self] in self?.goForward() })
    }
    return commands
  }

  func pageLeft(_ section: SidebarSection) {
    trafficPlaces.activate(spaceID: activeSpaceId)
    remember(section)
    trafficPlaces.leave()
  }

  func rememberPlace(on section: SidebarSection, unless isThere: Bool = false) {
    if section == selectedSidebarSection, !isThere {
      remember(section)
    }
  }

  private func remember(_ section: SidebarSection) {
    if isShownFromCollections {
      isShownFromCollections = false
    }
    if !isRetracingSteps {
      pageHistories[activeSpaceId, default: PageHistory()].left(place(on: section))
    }
  }

  private func place(on section: SidebarSection) -> HistoryPlace {
    switch section {
    case .allTraffic, .hostFilter, .deviceFilter:
      return .traffic(section, appStore.traffic.filter, section.trafficPage.flatMap(trafficPlaces.place(on:)))

    case .rules:
      return .rules(appStore.rules.openRuleID)

    case .sessions:
      guard let run = captureRunLibrary.openedRun else { return .sessions(appStore.sessions.selectedRunID) }
      let reading = captureRunLibrary.reading
      return .session(SessionPlace(
        runID: run.id,
        name: appStore.sessions.run(run.id)?.name ?? run.name,
        selection: TrafficSelection(row: appStore.traffic.selectedTransactionId, isOpen: appStore.traffic.isDockOpen),
        sort: reading.sort,
        filter: reading.filter,
        topRowID: reading.topRowID,
        hidden: appStore.traffic.hiddenSelection,
      ))

    case .collections:
      let request = appStore.collectionsRequest.editor?.id
      return .collections(request.map { .request($0) } ?? appStore.collections.selection)
    }
  }

  private func retrace(_ step: (inout PageHistory<HistoryPlace>, HistoryPlace) -> HistoryPlace?) {
    guard mainWindow?.alphaValue != 0, !isMainWindowCovered, var history = pageHistories[activeSpaceId] else { return }
    guard let place = step(&history, place(on: selectedSidebarSection)) else { return }
    pageHistories[activeSpaceId] = history
    uncoverPage()
    var atOnce = Transaction()
    atOnce.disablesAnimations = true
    isRetracingSteps = true
    withTransaction(atOnce) { show(place) }
    isRetracingSteps = false
    pageKeyboard.giveToList()
    bringMainWindowForward()
  }

  private func show(_ place: HistoryPlace) {
    switch place {
    case let .traffic(section, filter, place):
      if let page = section.trafficPage {
        trafficPlaces.activate(spaceID: activeSpaceId)
        trafficPlaces.restore(place, on: page)
      }
      appStore.send(.traffic(.placeRestored(filter)))
      selectedSidebarSection = section

    case let .rules(rule):
      selectedSidebarSection = .rules
      show(rule: rule)

    case let .sessions(run):
      selectedSidebarSection = .sessions
      closeOpenedSession()
      if let run, run != appStore.sessions.selectedRunID, appStore.sessions.run(run) != nil {
        appStore.send(.sessions(.focusRun(run)))
      }

    case let .session(session):
      selectedSidebarSection = .sessions
      show(session)

    case let .collections(selection):
      selectedSidebarSection = .collections
      show(selection)
    }
  }

  private func show(rule: UUID?) {
    let open = appStore.rules.openRuleID
    guard rule != open else { return }
    if let rule {
      if isActiveRule(rule) {
        appStore.send(.rules(.focusRule(rule)))
      }
    } else if let open, !appStore.rules.holdsExit {
      appStore.send(.rules(.ruleTapped(open)))
    }
  }

  private func isActiveRule(_ id: UUID) -> Bool {
    let rules = activeRules
    return rules.mapLocal.contains { $0.id == id } || rules.rewrite.contains { $0.id == id }
      || rules.breakpoints.contains { $0.id == id }
  }

  private func show(_ session: SessionPlace) {
    if captureRunLibrary.openedRun?.id != session.runID {
      closeOpenedSession()
      guard let run = appStore.sessions.run(session.runID), appStore.sessions.canOpen(run) else { return }
      captureRunLibrary.openRun(run)
      guard captureRunLibrary.openedRun?.id == run.id else { return }
    }
    appStore.send(.sessions(.binding(.set(\.selectedRunID, session.runID))))
    let reading = captureRunLibrary.reading
    reading.sort = session.sort
    reading.filter = session.filter
    reading.topRowID = session.topRowID
    if let row = session.selection.row {
      captureRunLibrary.hydrate(transactionId: row)
    }
    appStore.send(.traffic(.pageShown(selected: session.selection, hidden: session.hidden)))
  }

  private func show(_ selection: CollectionsSelection?) {
    let requests = appStore.collectionsRequest
    let collections = appStore.collections
    let isUnread = collections.library == CollectionsRequest.Value()
    switch selection {
    case let .request(id):
      if let tab = requests.tab(for: id) {
        if tab.id != requests.activeTabID {
          appStore.send(.collectionsRequest(.selectTab(tab.id)))
        }
      } else if isUnread || collections.request(id) != nil {
        appStore.send(.collections(.focusSavedRequest(id)))
      }

    case let .collection(id):
      if requests.editor != nil || selection != collections.selection, isUnread || collections.collection(id) != nil {
        appStore.send(.collections(.revealCollection(id)))
      }

    case nil:
      if requests.editor != nil || collections.selection != nil {
        appStore.send(.collections(.backButtonTapped))
      }
    }
  }
}
