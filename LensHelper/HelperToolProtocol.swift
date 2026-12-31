import Foundation

@objc
protocol HelperToolProtocol: NSObjectProtocol {
  nonisolated func beginSystemProxyOperation(
    token: String,
    withReply reply: @escaping (Bool) -> Void,
  )

  nonisolated func endSystemProxyOperation(
    token: String,
    withReply reply: @escaping (Bool) -> Void,
  )

  nonisolated func ping(withReply reply: @escaping (Bool) -> Void)

  nonisolated func setWebProxy(
    service: String,
    host: String,
    port: Int,
    withReply reply: @escaping (Bool, String) -> Void,
  )
  nonisolated func setSecureWebProxy(
    service: String,
    host: String,
    port: Int,
    withReply reply: @escaping (Bool, String) -> Void,
  )
  nonisolated func setWebProxyState(
    service: String,
    enabled: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  )
  nonisolated func setSecureWebProxyState(
    service: String,
    enabled: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  )
  nonisolated func setProxyBypassDomains(
    service: String,
    domains: [String],
    withReply reply: @escaping (Bool, String) -> Void,
  )
  nonisolated func getProxyBypassDomains(
    service: String,
    withReply reply: @escaping (Bool, [String], String) -> Void,
  )
  nonisolated func getNetworkServices(withReply reply: @escaping ([String]) -> Void)

  nonisolated func disableSystemProxyForAllServices(
    stopWatchingOnSuccess: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  )

  nonisolated func startWatchingProcess(
    pid: Int32,
    proxyHost: String,
    proxyPort: Int,
    withReply reply: @escaping (Bool) -> Void,
  )

  nonisolated func stopWatchingProcess(
    withReply reply: @escaping (Bool) -> Void
  )

  nonisolated func getWebProxyState(
    service: String,
    withReply reply: @escaping (Bool, String, Int) -> Void,
  )
  nonisolated func getWebProxyStateV3(
    service: String,
    withReply reply: @escaping (Bool, Bool, String, Int, Bool, String) -> Void,
  )

  nonisolated func getSecureWebProxyState(
    service: String,
    withReply reply: @escaping (Bool, String, Int) -> Void,
  )
  nonisolated func getSecureWebProxyStateV3(
    service: String,
    withReply reply: @escaping (Bool, Bool, String, Int, Bool, String) -> Void,
  )
  nonisolated func restoreProxyConfiguration(
    service: String,
    webEnabled: Bool,
    webHost: String,
    webPort: Int,
    secureWebEnabled: Bool,
    secureWebHost: String,
    secureWebPort: Int,
    bypassDomains: [String],
    withReply reply: @escaping (Bool, String) -> Void,
  )
}
