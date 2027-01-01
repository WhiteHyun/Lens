import AppKit
import LensFoundation
import ProxyEngine
import SwiftUI
import ToastUI
import TrafficFeature

struct SidebarSenderMenu: View {
  let page: TrafficPage
  let name: String

  @Environment(AppState.self) private var appState

  var body: some View {
    Button("Clear Traffic for \(name)") { appState.clearTrafficButtonTapped(for: page) }
    if let address = page.device?.address {
      Button("Copy Address") { copyAddressButtonTapped(address) }
    }
  }

  private func copyAddressButtonTapped(_ address: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(address, forType: .string)
    ToastCenter.shared.show(String(localized: "Copied address"), topic: .copied)
  }
}

struct SidebarHostMenu: View {
  let host: String
  let page: TrafficPage
  let sender: String?
  let isMuted: Bool
  var moveUp: (() -> Void)?
  var moveDown: (() -> Void)?

  @Environment(AppState.self) private var appState
  @Environment(\.inspectedHosts) private var inspectedHosts

  var body: some View {
    let name = InspectedHosts.normalized(host) ?? host
    if inspectedHosts.canRemove(name) {
      Button("Stop Inspecting") { inspectedHosts.remove(name) }
    } else if inspectedHosts.canAdd(name) {
      Button("Inspect Host") { inspectedHosts.add(name) }
    }
    Button("Clear Traffic for \(title)") { appState.clearTrafficButtonTapped(for: page) }
    if let moveUp {
      Button("Move Up", action: moveUp)
    }
    if let moveDown {
      Button("Move Down", action: moveDown)
    }
    Divider()
    Button(isMuted ? "Unmute Host" : "Mute Host") { appState.muteButtonTapped(host: host) }
  }

  private var title: String {
    let label = TrafficTransactionRow.hostLabel(host)
    return sender.map { "\(label) · \($0)" } ?? label
  }
}

struct SidebarDomainsMenu: View {
  @Binding var showsMutedHosts: Bool

  var body: some View {
    Button("Muted Hosts…") { showsMutedHosts = true }
  }
}
