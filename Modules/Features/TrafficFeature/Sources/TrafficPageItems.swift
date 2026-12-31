import LensDatabase
import LensFoundation
import ProxyEngine
import SwiftUI

struct TrafficPageLinks {
  let page: TrafficPage
  let mutedHosts: Set<String>
  let open: (_ page: TrafficPage, _ request: UUID) -> Void
  let toggleMute: (_ host: String) -> Void

  func isMuted(_ host: String) -> Bool {
    page.host != nil && mutedHosts.contains(MutedHostRecord.normalizedHost(host))
  }
}

struct TrafficPageItems: View {
  let request: HttpTransaction
  let sender: TrafficClient?
  let links: TrafficPageLinks

  var body: some View {
    let host = TrafficTransactionRow.hostLabel(request.host)
    if links.page.host == nil {
      Button("Show Only \(host)", action: showHost)
    }
    if let sender, links.page != links.page.narrowed(toSenderOf: request) {
      Button("Show Only \(request.clientApp?.titleWithSimulator ?? sender.localizedName())", action: showSender)
    }
    if !links.page.isWholeCapture {
      Button("Show All Traffic", action: showAll)
    }
    Button(links.isMuted(request.host) ? "Unmute \(host)" : "Mute \(host)", action: toggleMute)
  }

  private func showHost() {
    links.open(links.page.narrowed(toHostOf: request), request.id)
  }

  private func showSender() {
    links.open(links.page.narrowed(toSenderOf: request), request.id)
  }

  private func showAll() {
    links.open(.wholeCapture, request.id)
  }

  private func toggleMute() {
    links.toggleMute(request.host)
  }
}
