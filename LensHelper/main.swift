import Darwin
import Foundation
import SystemConfiguration

final class ProcessWatcher {
  private let stateQueue: DispatchQueue = .init(label: "com.whitehyun.Lens.HelperTool.processWatcher")
  private var processSource: DispatchSourceProcess?
  private var watchedEndpoint: (host: String, port: Int, operationToken: String?)?
  private var watchGeneration: UInt = 0
  private let onProcessExit: (String, Int, String?) -> Void

  init(onProcessExit: @escaping (String, Int, String?) -> Void) {
    self.onProcessExit = onProcessExit
  }

  func startWatching(
    pid: Int32,
    proxyHost: String,
    proxyPort: Int,
    operationToken: String?,
  ) -> Bool {
    guard pid > 0, !proxyHost.isEmpty, proxyPort > 0 else { return false }

    return stateQueue.sync {
      watchGeneration &+= 1
      let generation = watchGeneration
      processSource?.cancel()
      processSource = nil

      let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: stateQueue)

      source.setEventHandler { [weak self] in
        guard let self, generation == watchGeneration else { return }
        let endpoint = watchedEndpoint
        processSource = nil
        watchedEndpoint = nil
        guard let endpoint else { return }
        onProcessExit(endpoint.host, endpoint.port, endpoint.operationToken)
      }

      source.setCancelHandler { [weak self] in
        guard let self, generation == watchGeneration else { return }
        watchedEndpoint = nil
      }

      watchedEndpoint = (proxyHost, proxyPort, operationToken)
      processSource = source
      source.resume()
      return true
    }
  }

  func stopWatching() {
    stateQueue.sync {
      watchGeneration &+= 1
      processSource?.cancel()
      processSource = nil
      watchedEndpoint = nil
    }
  }
}

final class HelperToolDelegate: NSObject, NSXPCListenerDelegate {
  let processWatcher: ProcessWatcher
  private let networkSetupQueue: DispatchQueue
  private let operationCoordinator: SystemProxyOperationCoordinator

  override init() {
    let networkSetupQueue = DispatchQueue(label: "com.whitehyun.Lens.HelperTool.networkSetup", qos: .userInitiated)
    self.networkSetupQueue = networkSetupQueue
    operationCoordinator = .init()

    let cleanupService = HelperToolService(
      networkSetupQueue: networkSetupQueue,
      operationCoordinator: operationCoordinator,
    )
    processWatcher = ProcessWatcher { proxyHost, proxyPort, operationToken in
      cleanupService.enqueueProcessExitCleanup(
        proxyHost: proxyHost,
        proxyPort: proxyPort,
        operationToken: operationToken,
      )
    }
    super.init()
  }

  func listener(
    _: NSXPCListener,
    shouldAcceptNewConnection newConnection: NSXPCConnection,
  ) -> Bool {
    #if !DEBUG
    guard CodesignCheck.isValid(connection: newConnection) else {
      return false
    }
    #endif

    let service = HelperToolService(
      processWatcher: processWatcher,
      networkSetupQueue: networkSetupQueue,
      operationCoordinator: operationCoordinator,
    )
    newConnection.exportedInterface = NSXPCInterface(with: (any HelperToolProtocol).self)
    newConnection.exportedObject = service
    newConnection.invalidationHandler = {
      service.connectionInvalidated()
    }
    newConnection.resume()
    return true
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class HelperToolService: NSObject, HelperToolProtocol, @unchecked Sendable {
  private let networksetupPath = "/usr/sbin/networksetup"
  private let networkSetupProcessTimeout: TimeInterval
  private let processWatcher: ProcessWatcher
  private let networkSetupQueue: DispatchQueue
  private let operationCoordinator: SystemProxyOperationCoordinator
  private let operationTokenLock: NSLock = .init()
  private var operationToken: String?
  private var isConnectionInvalidated = false

  init(
    processWatcher: ProcessWatcher? = nil,
    networkSetupQueue: DispatchQueue = .init(
      label: "com.whitehyun.Lens.HelperTool.networkSetup",
      qos: .userInitiated,
    ),
    operationCoordinator: SystemProxyOperationCoordinator = .init(),
    networkSetupProcessTimeout: TimeInterval = 4,
  ) {
    self.processWatcher = processWatcher ?? ProcessWatcher(onProcessExit: { _, _, _ in })
    self.networkSetupQueue = networkSetupQueue
    self.operationCoordinator = operationCoordinator
    self.networkSetupProcessTimeout = networkSetupProcessTimeout
  }

  func beginSystemProxyOperation(
    token: String,
    withReply reply: @escaping (Bool) -> Void,
  ) {
    guard !token.isEmpty else {
      reply(false)
      return
    }
    let didClaim = operationTokenLock.withLock {
      guard !isConnectionInvalidated else { return false }
      operationToken = token
      operationCoordinator.claim(token)
      return true
    }
    reply(didClaim)
  }

  func endSystemProxyOperation(
    token: String,
    withReply reply: @escaping (Bool) -> Void,
  ) {
    operationCoordinator.finish(token)
    reply(true)
  }

  func ping(withReply reply: @escaping (Bool) -> Void) {
    reply(true)
  }

  fileprivate func connectionInvalidated() {
    let token = operationTokenLock.withLock {
      isConnectionInvalidated = true
      return operationToken
    }
    guard let token else { return }
    operationCoordinator.finish(token)
  }

  func setWebProxy(
    service: String,
    host: String,
    port: Int,
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    runNetworkSetup(arguments: ["-setwebproxy", service, host, String(port)], reply: reply)
  }

  func setSecureWebProxy(
    service: String,
    host: String,
    port: Int,
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    runNetworkSetup(arguments: ["-setsecurewebproxy", service, host, String(port)], reply: reply)
  }

  func setWebProxyState(
    service: String,
    enabled: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    runNetworkSetup(arguments: ["-setwebproxystate", service, enabled ? "on" : "off"], reply: reply)
  }

  func setSecureWebProxyState(
    service: String,
    enabled: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    runNetworkSetup(arguments: ["-setsecurewebproxystate", service, enabled ? "on" : "off"], reply: reply)
  }

  func setProxyBypassDomains(
    service: String,
    domains: [String],
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    var args = ["-setproxybypassdomains", service]
    args.append(contentsOf: domains.isEmpty ? ["Empty"] : domains)
    runNetworkSetup(arguments: args, reply: reply)
  }

  func getProxyBypassDomains(
    service: String,
    withReply reply: @escaping (Bool, [String], String) -> Void,
  ) {
    let result = runNetworkSetupForOutput(arguments: ["-getproxybypassdomains", service])
    guard result.success else {
      reply(false, [], result.message)
      return
    }
    reply(true, Self.parseProxyBypassDomainsOutput(result.output), "")
  }

  func getNetworkServices(
    withReply reply: @escaping ([String]) -> Void
  ) {
    let result = runNetworkSetupForOutput(arguments: ["-listallnetworkservices"])
    reply(result.success ? Self.parseNetworkServicesOutput(result.output) : [])
  }

  func disableSystemProxyForAllServices(
    stopWatchingOnSuccess: Bool,
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    let result = disableSystemProxiesForAllServices(stopWatchingOnSuccess: stopWatchingOnSuccess)
    reply(result.success, result.message)
  }

  func startWatchingProcess(
    pid: Int32,
    proxyHost: String,
    proxyPort: Int,
    withReply reply: @escaping (Bool) -> Void,
  ) {
    let success = networkSetupQueue.sync {
      guard operationIsCurrent else { return false }
      let token = operationTokenLock.withLock { operationToken }
      let started = processWatcher.startWatching(
        pid: pid,
        proxyHost: proxyHost,
        proxyPort: proxyPort,
        operationToken: token,
      )
      if started {
        guard operationCoordinator.watcherStarted(token: token) else {
          processWatcher.stopWatching()
          return false
        }
      }
      return started
    }
    reply(success)
  }

  func stopWatchingProcess(
    withReply reply: @escaping (Bool) -> Void
  ) {
    let success = networkSetupQueue.sync {
      guard operationIsCurrent else { return false }
      let token = operationTokenLock.withLock { operationToken }
      processWatcher.stopWatching()
      operationCoordinator.watcherStopped(token: token)
      return true
    }
    reply(success)
  }

  func getWebProxyState(
    service: String,
    withReply reply: @escaping (Bool, String, Int) -> Void,
  ) {
    getWebProxyStateV3(service: service) { _, enabled, host, port, _, _ in
      reply(enabled, host, port)
    }
  }

  func getWebProxyStateV3(
    service: String,
    withReply reply: @escaping (Bool, Bool, String, Int, Bool, String) -> Void,
  ) {
    let result = runNetworkSetupForOutput(arguments: ["-getwebproxy", service])
    guard result.success else {
      reply(false, false, "", 0, false, result.message)
      return
    }
    let state = Self.parseWebProxyOutput(result.output)
    reply(true, state.enabled, state.host, state.port, state.authenticated, "")
  }

  func getSecureWebProxyState(
    service: String,
    withReply reply: @escaping (Bool, String, Int) -> Void,
  ) {
    getSecureWebProxyStateV3(service: service) { _, enabled, host, port, _, _ in
      reply(enabled, host, port)
    }
  }

  func getSecureWebProxyStateV3(
    service: String,
    withReply reply: @escaping (Bool, Bool, String, Int, Bool, String) -> Void,
  ) {
    let result = runNetworkSetupForOutput(arguments: ["-getsecurewebproxy", service])
    guard result.success else {
      reply(false, false, "", 0, false, result.message)
      return
    }
    let state = Self.parseWebProxyOutput(result.output)
    reply(true, state.enabled, state.host, state.port, state.authenticated, "")
  }

  func restoreProxyConfiguration(
    service: String,
    webEnabled: Bool,
    webHost: String,
    webPort: Int,
    secureWebEnabled: Bool,
    secureWebHost: String,
    secureWebPort: Int,
    bypassDomains: [String],
    withReply reply: @escaping (Bool, String) -> Void,
  ) {
    let result = networkSetupQueue.sync {
      guard operationIsCurrent else { return Self.supersededResult }
      return Self.restoreProxyConfiguration(
        service: service,
        webEnabled: webEnabled,
        webHost: webHost,
        webPort: webPort,
        secureWebEnabled: secureWebEnabled,
        secureWebHost: secureWebHost,
        secureWebPort: secureWebPort,
        bypassDomains: bypassDomains,
      )
    }
    reply(result.success, result.message)
  }

  static func parseWebProxyOutput(
    _ output: String
  ) -> (enabled: Bool, host: String, port: Int, authenticated: Bool) {
    var enabled = false
    var host = ""
    var port = 0
    var authenticated = false

    for line in output.components(separatedBy: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("Enabled:") {
        enabled = trimmed.hasSuffix("Yes")
      } else if trimmed.hasPrefix("Server:") {
        host = String(trimmed.dropFirst("Server:".count)).trimmingCharacters(in: .whitespaces)
      } else if trimmed.hasPrefix("Port:") {
        let portStr = String(trimmed.dropFirst("Port:".count)).trimmingCharacters(in: .whitespaces)
        port = Int(portStr) ?? 0
      } else if trimmed.hasPrefix("Authenticated Proxy Enabled:") {
        let value = trimmed
          .dropFirst("Authenticated Proxy Enabled:".count)
          .trimmingCharacters(in: .whitespaces)
          .lowercased()
        authenticated = value == "1" || value == "yes" || value == "true"
      }
    }

    return (enabled, host, port, authenticated)
  }

  static func parseNetworkServicesOutput(_ output: String) -> [String] {
    output.components(separatedBy: "\n").dropFirst().compactMap { line in
      let service = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !service.isEmpty else { return nil }
      return String(service.drop(while: { $0 == "*" || $0 == " " }))
    }
  }

  static func parseProxyBypassDomainsOutput(_ output: String) -> [String] {
    output
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !$0.hasPrefix("There aren't any") }
  }

  private static func restoreProxyConfiguration(
    service name: String,
    webEnabled: Bool,
    webHost: String,
    webPort: Int,
    secureWebEnabled: Bool,
    secureWebHost: String,
    secureWebPort: Int,
    bypassDomains: [String],
  ) -> (success: Bool, message: String) {
    guard
      let preferences = SCPreferencesCreate(nil, "LensHelper" as CFString, nil),
      let services = SCNetworkServiceCopyAll(preferences) as? [SCNetworkService],
      let service = services.first(where: { SCNetworkServiceGetName($0) as String? == name }),
      let proxyProtocol = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
    else { return (false, "Could not open the proxy configuration for \(name)") }

    var configuration = SCNetworkProtocolGetConfiguration(proxyProtocol) as? [String: Any] ?? [:]
    let endpoints = [
      (
        kSCPropNetProxiesHTTPEnable,
        kSCPropNetProxiesHTTPProxy,
        kSCPropNetProxiesHTTPPort,
        webEnabled,
        webHost,
        webPort,
      ),
      (
        kSCPropNetProxiesHTTPSEnable,
        kSCPropNetProxiesHTTPSProxy,
        kSCPropNetProxiesHTTPSPort,
        secureWebEnabled,
        secureWebHost,
        secureWebPort,
      ),
    ]
    for (enabledKey, hostKey, portKey, enabled, host, port) in endpoints {
      configuration[enabledKey as String] = NSNumber(value: enabled ? 1 : 0)
      if host.isEmpty || port == 0 {
        configuration.removeValue(forKey: hostKey as String)
        configuration.removeValue(forKey: portKey as String)
      } else {
        configuration[hostKey as String] = host
        configuration[portKey as String] = port
      }
    }
    configuration[kSCPropNetProxiesExceptionsList as String] = bypassDomains
    guard
      SCNetworkProtocolSetConfiguration(proxyProtocol, configuration as CFDictionary),
      SCPreferencesCommitChanges(preferences),
      SCPreferencesApplyChanges(preferences)
    else { return (false, "Could not atomically restore the proxy configuration for \(name)") }
    return (true, "")
  }

  fileprivate func disableSystemProxiesForAllServices(
    stopWatchingOnSuccess: Bool
  ) -> (success: Bool, message: String) {
    networkSetupQueue.sync {
      guard operationIsCurrent else { return Self.supersededResult }
      let result = disableSystemProxiesForAllServicesUnlocked()
      guard result.success else { return result }
      guard operationIsCurrent else { return Self.supersededResult }
      if stopWatchingOnSuccess {
        let token = operationTokenLock.withLock { operationToken }
        processWatcher.stopWatching()
        operationCoordinator.watcherStopped(token: token)
      }
      return (true, "")
    }
  }

  fileprivate func enqueueProcessExitCleanup(
    proxyHost: String,
    proxyPort: Int,
    operationToken: String?,
  ) {
    let operationCoordinator = operationCoordinator
    networkSetupQueue.async { [self, operationCoordinator] in
      defer { operationCoordinator.watchedProcessExited(token: operationToken) }
      _ = disableOwnedSystemProxiesUnlocked(
        proxyHost: proxyHost,
        proxyPort: proxyPort,
        watcherToken: operationToken,
      )
    }
  }

  private func runNetworkSetup(
    arguments: [String],
    reply: @escaping (Bool, String) -> Void,
  ) {
    let result = networkSetupQueue.sync {
      guard operationIsCurrent else { return Self.supersededProcessResult }
      return runNetworkSetupProcess(arguments: arguments)
    }
    reply(result.success, result.message)
  }

  private func runNetworkSetupForOutput(
    arguments: [String]
  ) -> (success: Bool, output: String, message: String) {
    networkSetupQueue.sync {
      runNetworkSetupProcess(arguments: arguments)
    }
  }

  private var operationIsCurrent: Bool {
    guard let token = operationTokenLock.withLock({ operationToken }) else {
      return operationCoordinator.allowsTokenlessOperation
    }
    return operationCoordinator.isCurrent(token)
  }

  private static let supersededResult = (
    success: false,
    message: "The helper operation was superseded by a newer request",
  )

  private static let supersededProcessResult = (
    success: false,
    output: "",
    message: "The helper operation was superseded by a newer request",
  )

  private func runNetworkSetupProcess(
    arguments: [String]
  ) -> (success: Bool, output: String, message: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: networksetupPath)
    process.arguments = arguments

    let outputPipe = Pipe()
    let errorPipe = Pipe()
    process.standardOutput = outputPipe
    process.standardError = errorPipe

    do {
      let termination = DispatchSemaphore(value: 0)
      process.terminationHandler = { _ in termination.signal() }
      try process.run()
      guard termination.wait(timeout: .now() + networkSetupProcessTimeout) == .success else {
        terminate(process, termination: termination)
        return (
          false,
          "",
          "networksetup timed out after \(networkSetupProcessTimeout) seconds",
        )
      }

      let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
      let output = String(data: outputData, encoding: .utf8) ?? ""
      guard process.terminationStatus == 0 else {
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        let errorOutput = String(data: errorData, encoding: .utf8) ?? "Unknown error"
        return (false, output, "networksetup exited with code \(process.terminationStatus): \(errorOutput)")
      }
      return (true, output, "")
    } catch {
      return (false, "", "Failed to run networksetup: \(error.localizedDescription)")
    }
  }

  private func terminate(_ process: Process, termination: DispatchSemaphore) {
    if process.isRunning {
      process.terminate()
    }
    guard termination.wait(timeout: .now() + 0.25) == .timedOut else { return }
    guard process.isRunning else {
      process.waitUntilExit()
      return
    }
    let killResult = Darwin.kill(process.processIdentifier, SIGKILL)
    guard killResult == 0 || errno == ESRCH else {
      process.waitUntilExit()
      return
    }
    process.waitUntilExit()
  }

  private func disableSystemProxiesForAllServicesUnlocked() -> (success: Bool, message: String) {
    let servicesResult = runNetworkSetupProcess(arguments: ["-listallnetworkservices"])
    guard servicesResult.success else { return (false, servicesResult.message) }

    let services = Self.parseNetworkServicesOutput(servicesResult.output)
    guard !services.isEmpty else { return (false, "No network services found") }

    var failures = [String]()
    for service in services {
      for (label, command) in [("HTTP", "-setwebproxystate"), ("HTTPS", "-setsecurewebproxystate")] {
        guard operationIsCurrent else { return Self.supersededResult }
        let result = runNetworkSetupProcess(arguments: [command, service, "off"])
        if !result.success {
          failures.append("\(service) \(label): \(result.message)")
        }
      }
    }

    guard failures.isEmpty else {
      return (false, failures.joined(separator: "\n"))
    }
    return (true, "")
  }

  private func disableOwnedSystemProxiesUnlocked(
    proxyHost: String,
    proxyPort: Int,
    watcherToken: String?,
  ) -> (success: Bool, message: String) {
    guard operationCoordinator.isActiveWatcher(token: watcherToken) else {
      return Self.supersededResult
    }
    let servicesResult = runNetworkSetupProcess(arguments: ["-listallnetworkservices"])
    guard servicesResult.success else { return (false, servicesResult.message) }

    let services = Self.parseNetworkServicesOutput(servicesResult.output)
    guard !services.isEmpty else { return (false, "No network services found") }

    var failures = [String]()
    for service in services {
      guard operationCoordinator.isActiveWatcher(token: watcherToken) else {
        return Self.supersededResult
      }
      let endpoints = [
        ("HTTP", "-getwebproxy", "-setwebproxystate"),
        ("HTTPS", "-getsecurewebproxy", "-setsecurewebproxystate"),
      ]
      for (label, getCommand, disableCommand) in endpoints {
        guard operationCoordinator.isActiveWatcher(token: watcherToken) else {
          return Self.supersededResult
        }
        disableOwnedProxy(
          service: service,
          stateArguments: [getCommand, service],
          disableArguments: [disableCommand, service, "off"],
          label: label,
          proxyHost: proxyHost,
          proxyPort: proxyPort,
          watcherToken: watcherToken,
          failures: &failures,
        )
      }
    }

    guard failures.isEmpty else {
      return (false, failures.joined(separator: "\n"))
    }
    return (true, "")
  }

  private func disableOwnedProxy(
    service: String,
    stateArguments: [String],
    disableArguments: [String],
    label: String,
    proxyHost: String,
    proxyPort: Int,
    watcherToken: String?,
    failures: inout [String],
  ) {
    let stateResult = runNetworkSetupProcess(arguments: stateArguments)
    guard stateResult.success else {
      failures.append("\(service) \(label) query: \(stateResult.message)")
      return
    }

    let state = Self.parseWebProxyOutput(stateResult.output)
    guard state.enabled, state.host == proxyHost, state.port == proxyPort else { return }
    guard operationCoordinator.isActiveWatcher(token: watcherToken) else {
      failures.append(Self.supersededResult.message)
      return
    }

    let disableResult = runNetworkSetupProcess(arguments: disableArguments)
    if !disableResult.success {
      failures.append("\(service) \(label): \(disableResult.message)")
    }
  }
}

let delegate: HelperToolDelegate = .init()
let listener: NSXPCListener = .init(machServiceName: "com.whitehyun.Lens.HelperTool")
listener.delegate = delegate
listener.resume()
RunLoop.current.run()
