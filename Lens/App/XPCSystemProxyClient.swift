import Foundation

private nonisolated let systemProxyHelperMachServiceName = "com.whitehyun.Lens.HelperTool"

nonisolated struct SystemProxyClientCallError: Error, LocalizedError, Sendable {
  var message: String
  var errorDescription: String? {
    message
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class XPCConnectionErrorState: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var message: String?

  func record(_ error: any Error) {
    lock.withLock { message = error.localizedDescription }
  }

  func take() -> String? {
    lock.withLock {
      defer { message = nil }
      return message
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class XPCOperationLeaseState: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var hasClaimedOperation = false
  private var keepsWatcherLease = false

  func claimed() {
    lock.withLock { hasClaimedOperation = true }
  }

  func watcherStarted() {
    lock.withLock { keepsWatcherLease = true }
  }

  func watcherStopped() {
    lock.withLock { keepsWatcherLease = false }
  }

  func shouldFinish() -> Bool {
    lock.withLock {
      defer { hasClaimedOperation = false }
      return hasClaimedOperation && !keepsWatcherLease
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
final nonisolated class XPCSystemProxyClient: SystemProxyClient, @unchecked Sendable {
  private let connection: NSXPCConnection
  private let proxy: any HelperToolProtocol
  private let connectionErrors: XPCConnectionErrorState
  private let leaseState: XPCOperationLeaseState = .init()
  private let operationToken = UUID().uuidString

  init() throws {
    let connectionErrors = XPCConnectionErrorState()
    let connection = NSXPCConnection(machServiceName: systemProxyHelperMachServiceName)
    connection.remoteObjectInterface = NSXPCInterface(with: (any HelperToolProtocol).self)
    connection.resume()

    guard
      let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler({ error in
        connectionErrors.record(error)
      }) as? any HelperToolProtocol
    else {
      connection.invalidate()
      throw SystemProxyClientCallError(message: "Could not connect to the Lens helper")
    }

    self.connection = connection
    self.proxy = proxy
    self.connectionErrors = connectionErrors
    try throwConnectionErrorIfNeeded()
  }

  func healthCheck() throws {
    try requireSuccess(message: "The Lens helper could not start a system proxy operation") { reply in
      proxy.beginSystemProxyOperation(token: operationToken, withReply: reply)
    }
    leaseState.claimed()
    try requireSuccess(message: "The Lens helper did not respond") { reply in
      proxy.ping(withReply: reply)
    }
  }

  func networkServices(usingLegacySelector _: Bool) throws -> [String] {
    var services = [String]()
    proxy.getNetworkServices { services = $0 }
    try throwConnectionErrorIfNeeded()
    services = Self.normalizeNetworkServices(services)
    guard !services.isEmpty else { throw SystemProxyClientCallError(message: "The helper returned no network services") }
    return services
  }

  static func normalizeNetworkServices(_ services: [String]) -> [String] {
    services.compactMap { line in
      let service = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !service.isEmpty else { return nil }
      return String(service.drop(while: { $0 == "*" || $0 == " " }))
    }
  }

  func webProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot {
    try readProxyState(service: service, kind: "HTTP") { reply in
      if usingLegacySelector {
        proxy.getWebProxyState(service: service) { reply(true, $0, $1, $2, false, "") }
      } else {
        proxy.getWebProxyStateV3(service: service, withReply: reply)
      }
    }
  }

  func secureWebProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot {
    try readProxyState(service: service, kind: "HTTPS") { reply in
      if usingLegacySelector {
        proxy.getSecureWebProxyState(service: service) { reply(true, $0, $1, $2, false, "") }
      } else {
        proxy.getSecureWebProxyStateV3(service: service, withReply: reply)
      }
    }
  }

  func proxyBypassDomains(for service: String) throws -> [String] {
    var success = false
    var domains = [String]()
    var message = "The helper could not read proxy bypass domains for \(service)"
    proxy.getProxyBypassDomains(service: service) {
      success = $0
      domains = $1
      if !$2.isEmpty {
        message = $2
      }
    }
    try throwConnectionErrorIfNeeded()
    guard success else { throw SystemProxyClientCallError(message: message) }
    return domains
  }

  func restoreProxyConfiguration(_ snapshot: SystemProxyServiceSnapshot) throws {
    try perform { reply in
      proxy.restoreProxyConfiguration(
        service: snapshot.service,
        webEnabled: snapshot.web.isEnabled,
        webHost: snapshot.web.host,
        webPort: snapshot.web.port,
        secureWebEnabled: snapshot.secureWeb.isEnabled,
        secureWebHost: snapshot.secureWeb.host,
        secureWebPort: snapshot.secureWeb.port,
        bypassDomains: snapshot.bypassDomains,
        withReply: reply,
      )
    }
  }

  func setWebProxy(service: String, host: String, port: Int) throws {
    try perform { proxy.setWebProxy(service: service, host: host, port: port, withReply: $0) }
  }

  func setSecureWebProxy(service: String, host: String, port: Int) throws {
    try perform { proxy.setSecureWebProxy(service: service, host: host, port: port, withReply: $0) }
  }

  func setWebProxyState(service: String, enabled: Bool) throws {
    try perform { proxy.setWebProxyState(service: service, enabled: enabled, withReply: $0) }
  }

  func setSecureWebProxyState(service: String, enabled: Bool) throws {
    try perform { proxy.setSecureWebProxyState(service: service, enabled: enabled, withReply: $0) }
  }

  func setProxyBypassDomains(service: String, domains: [String]) throws {
    try perform { proxy.setProxyBypassDomains(service: service, domains: domains, withReply: $0) }
  }

  func startWatchingProcess(pid: Int32, proxyHost: String, proxyPort: Int) throws {
    try requireSuccess(message: "The helper could not watch the Lens process") { reply in
      proxy.startWatchingProcess(pid: pid, proxyHost: proxyHost, proxyPort: proxyPort, withReply: reply)
    }
    leaseState.watcherStarted()
  }

  func stopWatchingProcess() throws {
    try requireSuccess(message: "The helper could not stop process watching", operation: proxy.stopWatchingProcess)
    leaseState.watcherStopped()
  }

  func finishOperation() {
    guard leaseState.shouldFinish() else { return }
    _ = try? requireSuccess(message: "The helper could not finish the system proxy operation") { reply in
      proxy.endSystemProxyOperation(token: operationToken, withReply: reply)
    }
  }

  func invalidate() {
    connection.invalidate()
  }

  private func readProxyState(
    service: String,
    kind: String,
    operation: (@escaping (Bool, Bool, String, Int, Bool, String) -> Void) -> Void,
  ) throws -> SystemProxyEndpointSnapshot {
    var result = SystemProxyEndpointSnapshot(isEnabled: false, host: "", port: 0)
    var message = "The helper could not read the \(kind) proxy for \(service)"
    var success = false
    operation {
      success = $0
      result = .init(isEnabled: $1, host: $2, port: $3, isAuthenticated: $4)
      if !$5.isEmpty {
        message = $5
      }
    }
    try throwConnectionErrorIfNeeded()
    guard success else { throw SystemProxyClientCallError(message: message) }
    return result
  }

  private func requireSuccess(
    message: String,
    operation: (@escaping (Bool) -> Void) -> Void,
  ) throws {
    var success = false
    operation { success = $0 }
    try throwConnectionErrorIfNeeded()
    guard success else { throw SystemProxyClientCallError(message: message) }
  }

  private func perform(_ operation: (@escaping (Bool, String) -> Void) -> Void) throws {
    var success = false
    var message = "The helper operation failed"
    operation { operationSucceeded, operationMessage in
      success = operationSucceeded
      if !operationMessage.isEmpty {
        message = operationMessage
      }
    }
    try throwConnectionErrorIfNeeded()
    guard success else { throw SystemProxyClientCallError(message: message) }
  }

  private func throwConnectionErrorIfNeeded() throws {
    if let message = connectionErrors.take() {
      throw SystemProxyClientCallError(message: message)
    }
  }
}
