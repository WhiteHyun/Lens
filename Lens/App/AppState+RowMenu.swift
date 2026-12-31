import Foundation
import LensDatabase
import LensPersistence
import ToastUI
import TrafficFeature

extension AppState {
  func openTrafficPage(_ page: TrafficPage, with request: UUID) {
    trafficPlaces.bring(request, to: page)
    chosenSection = SidebarSection(page)
  }

  func muteButtonTapped(host: String) {
    toggleMute(host: host)
    guard isHostMuted(host) else { return }
    let space = activeSpaceId
    ToastCenter.shared.show(
      String(localized: "Muted \(TrafficTransactionRow.hostLabel(host))"),
      action: String(localized: "Undo"),
    ) { [weak self] in self?.unmute(host, in: space) }
  }

  private func unmute(_ host: String, in space: UUID) {
    guard space != activeSpaceId else {
      if isHostMuted(host) {
        toggleMute(host: host)
      }
      return
    }
    guard let persistence else { return }
    let muted = persistence.loadMutedHosts(forSpace: space)
    persistMutedHosts(muted.subtracting([MutedHostRecord.normalizedHost(host)]), forSpace: space)
  }
}

extension SidebarSection {
  init(_ page: TrafficPage) {
    self =
      if let device = page.device {
        .deviceFilter(device, app: page.app, host: page.host)
      } else if let host = page.host {
        .hostFilter(host)
      } else {
        .allTraffic
      }
  }
}
