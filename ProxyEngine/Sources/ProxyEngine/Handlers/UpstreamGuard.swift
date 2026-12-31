import Foundation
import NIOCore
import SystemConfiguration

struct UpstreamGuard {
  let isOtherDevice: Bool
  let proxyAddress: String?
  let proxyPort: Int?

  func permits(_ upstream: any Channel, isRedirected: Bool) -> Bool {
    guard isOtherDevice else { return true }
    guard let remote = upstream.remoteAddress, let address = remote.ipAddress else { return false }
    if remote.port == proxyPort, TrafficClientID.isOnThisMac(client: address, proxy: upstream.localAddress?.ipAddress) {
      return false
    }
    return isRedirected || !TrafficClientID.isLoopback(address)
  }

  func address(
    of host: String,
    isRedirected: Bool,
    macName: @autoclosure () -> String? = SCDynamicStoreCopyLocalHostName(nil).map { "\($0).local" },
  ) -> String {
    guard isOtherDevice, !isRedirected, let proxyAddress, !TrafficClientID.isLinkLocal(proxyAddress) else { return host }
    let name = (host.hasSuffix(".") ? String(host.dropLast()) : host).lowercased()
    guard name.hasSuffix(".local"), name == macName()?.lowercased() else { return host }
    return proxyAddress
  }
}
