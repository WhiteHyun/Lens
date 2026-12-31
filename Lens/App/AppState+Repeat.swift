import AppFeature
import BreakpointQueueFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import ToastUI
import TrafficFeature
import TransactionDetailUI

extension AppState {
  func repeatMenuItemSelected() {
    guard !isKeyHeldDown else { return }
    Task { await repeatSelectedTransaction() }
  }

  func repeatSelectedTransaction() async {
    guard let transaction = repeatableTransaction, readSessionBody(of: transaction) else { return }
    if captureRunLibrary.isViewingSnapshot {
      appStore.send(.traffic(.repeatButtonTapped(RepeatableRequest(from: transaction), from: .session)))
      return
    }
    guard await trafficBodyLoader.load(transaction) else {
      tellRequestIsGone()
      return
    }
    let request = RepeatableRequest(from: transaction)
    appStore.send(.traffic(.repeatButtonTapped(request, from: .command(openedRow: transaction.id))))
  }

  func repeatMayHaveArrived() {
    guard
      let id = appStore.traffic.awaitedRepeat?.id, trafficMirror.transaction(byId: id) != nil,
      !isTrafficListInSight
    else { return }
    appStore.send(.traffic(.repeatHidden(id, isFinal: true)))
  }

  private var isTrafficListInSight: Bool {
    selectedSidebarSection.trafficPage != nil && !appStore.traffic.queue.isPresented && !isManagingSpaces
      && isMainWindowInFront
  }

  func repeatIsHidden(_ id: UUID) {
    ToastCenter.shared.show(String(localized: "Sent again"), action: String(localized: "Show")) { [weak self] in
      self?.showRepeatedRequest(id)
    }
  }

  func repeatFailed(_ reason: String) {
    ToastCenter.shared.show(reason, kind: .failure)
  }

  func showRepeatedRequest(_ id: UUID) {
    guard goToList(of: id) else { return }
    appStore.send(.traffic(.showRepeatTapped(id)))
    bringMainWindowForward()
  }

  func goToList(of id: UUID) -> Bool {
    guard let transaction = trafficMirror.transaction(byId: id) else {
      tellRequestIsGone()
      return false
    }
    let section = section(listing: transaction)
    rememberPlace(on: section, unless: appStore.traffic.isDockOpen && selectedTransaction?.id == id)
    selectedSidebarSection = section
    isManagingSpaces = false
    closeBreakpointQueue()
    return true
  }

  private func section(listing transaction: HttpTransaction) -> SidebarSection {
    let isMuted = isHostMuted(transaction.host)
    if let page = selectedSidebarSection.trafficPage, page.holds(transaction), !isMuted || page.host != nil {
      return selectedSidebarSection
    }
    return isMuted ? .hostFilter(transaction.host) : .allTraffic
  }

  private func tellRequestIsGone() {
    ToastCenter.shared.show(String(localized: "This request is no longer captured"), kind: .failure)
  }
}
