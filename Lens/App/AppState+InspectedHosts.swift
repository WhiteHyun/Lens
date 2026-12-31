import Foundation
import LensFoundation
import ProxyEngine
import ToastUI

extension AppState {
  var inspectedHostsContext: InspectedHostsContext {
    InspectedHostsContext(
      hosts: proxyConfiguration.inspectedHosts,
      isInspectionEnabled: proxyConfiguration.mitmEnabled,
      add: { [weak self] host in self?.inspectHostButtonTapped(host) },
      remove: { [weak self] host in self?.stopInspectingButtonTapped(host) },
    )
  }

  func inspectHostButtonTapped(_ host: String) {
    guard let added = inspectHost(host) else { return }
    ToastCenter.shared.show(
      String(localized: "Inspecting \(added)"),
      topic: .inspectedHosts,
      action: String(localized: "Undo"),
    ) { [weak self] in self?.stopInspecting(added) }
  }

  func stopInspectingButtonTapped(_ host: String) {
    guard let removed = stopInspecting(host) else { return }
    ToastCenter.shared.show(
      String(localized: "Stopped inspecting \(removed)"),
      topic: .inspectedHosts,
      action: String(localized: "Undo"),
    ) { [weak self] in self?.inspectHost(removed) }
  }

  @discardableResult
  func inspectHost(_ host: String) -> String? {
    guard let host = InspectedHosts.normalized(host), !proxyConfiguration.isHostInspected(host) else { return nil }
    proxyConfiguration.inspectedHosts.append(host)
    return host
  }

  @discardableResult
  func stopInspecting(_ host: String) -> String? {
    guard let host = InspectedHosts.normalized(host) else { return nil }
    let hosts = proxyConfiguration.inspectedHosts.filter { InspectedHosts.normalized($0) != host }
    guard hosts.count != proxyConfiguration.inspectedHosts.count else { return nil }
    proxyConfiguration.inspectedHosts = hosts
    return host
  }
}
