import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import ProxyEngine

extension MCPRuleControl {
  func startProxy(client: ClientIdentity?) async throws(ControlFailure) -> String {
    try await perform("Start the proxy", client: client) { appState throws(ControlFailure) in
      if !appState.isProxyRunning {
        do {
          try await appState.startProxy(followsMacRouting: false)
        } catch {
          throw ControlFailure("Lens couldn't start the proxy: \(englishDescription(of: error))")
        }
      }
      return appState.advertisedProxyEndpoint.displayAddress
    }
  }

  func stopProxy(client: ClientIdentity?) async throws(ControlFailure) {
    try await perform("Stop the proxy", client: client) { appState throws(ControlFailure) in
      guard appState.isProxyRunning else { return }
      if appState.captureRecorder.isRecording {
        _ = try await self.finishRecording(in: appState)
      }
      do {
        try await appState.stopProxy(disableSystemProxy: true)
      } catch {
        throw ControlFailure("Lens couldn't stop the proxy: \(englishDescription(of: error))")
      }
    }
  }

  func setSystemProxy(_ enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> Bool {
    try await perform("Turn \(enabled ? "on" : "off") the system proxy", client: client) {
      appState throws(ControlFailure) in
      if enabled {
        try await self.turnOnSystemProxy(in: appState, client: client)
      } else {
        try await self.turnOffSystemProxy(in: appState)
      }
    }
  }

  private func turnOnSystemProxy(in appState: AppState, client: ClientIdentity?) async throws(ControlFailure) -> Bool {
    let manager = appState.systemProxyManager
    try Self.requireRunningProxy(appState)
    await manager.refreshEnabledConfiguration()
    if manager.isRoutingMacTraffic, appState.routesMacTraffic {
      return false
    }
    await manager.refreshHelperStatusDetectingManualLoad()
    guard manager.helperStatus == .installed else {
      throw ControlFailure(
        "Lens's Helper, which changes the system proxy, isn't set up on this Mac. Ask the user to turn on System Proxy "
          + "at the bottom of Lens's sidebar and follow what it says there, then try again."
      )
    }
    _ = try await networkApproval.authorize(.systemProxy(client: Self.name(client)))
    try Self.requireRunningProxy(appState)
    let previousChoice = appState.routesMacTraffic
    if manager.isRoutingMacTraffic, previousChoice {
      return false
    }
    if let failure = await appState.routeMacTraffic(true) {
      appState.routesMacTraffic = previousChoice
      if !previousChoice {
        manager.cancelEnableIntent()
      }
      throw ControlFailure("Lens couldn't turn on the system proxy: \(englishDescription(of: failure))")
    }
    guard manager.isRoutingMacTraffic else {
      throw ControlFailure("The system proxy or the proxy was turned off in Lens at the same moment. Call get_status.")
    }
    return true
  }

  private func turnOffSystemProxy(in appState: AppState) async throws(ControlFailure) -> Bool {
    let manager = appState.systemProxyManager
    guard appState.routesMacTraffic || manager.isSystemProxyEnabled || manager.requiresRecovery else { return false }
    appState.routesMacTraffic = false
    if case let .failure(failure) = await appState.disableSystemProxy() {
      throw ControlFailure("Lens couldn't turn off the system proxy: \(englishDescription(of: failure))")
    }
    return true
  }

  private static func requireRunningProxy(_ appState: AppState) throws(ControlFailure) {
    guard appState.isProxyRunning else {
      throw ControlFailure("Lens's proxy isn't running, so this Mac would lose its connection. Call start_proxy first.")
    }
  }

  func setCapturePaused(_ paused: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try await perform(paused ? "Pause capture" : "Resume capture", client: client) { appState throws(ControlFailure) in
      appState.core.setCapturePaused(paused)
    }
  }

  func inspectedHosts() async -> [String] {
    appState?.proxyConfiguration.inspectedHosts ?? []
  }

  func inspectHost(_ host: String, client: ClientIdentity?) async throws(ControlFailure) -> [String] {
    try await perform("Inspect \(host)", client: client) { appState throws(ControlFailure) in
      appState.inspectHost(host)
      return appState.proxyConfiguration.inspectedHosts
    }
  }

  func sessions() async -> SessionList {
    guard let appState else { return SessionList(spaceName: "") }
    let recorder = appState.captureRecorder
    let recording = recorder.activeRunId.map { id in
      SessionSummary(
        id: id,
        name: recorder.activeMetadata.resolvedName,
        kind: .recording,
        startedAt: recorder.startedAt ?? .now,
        completedAt: nil,
        transactionCount: recorder.recordedTransactions.count,
        tags: recorder.activeMetadata.normalizedTags,
        environment: recorder.activeMetadata.normalizedEnvironment,
        device: recorder.activeMetadata.normalizedDeviceLabel,
        notes: recorder.activeMetadata.normalizedNotes,
      )
    }
    return SessionList(
      spaceName: appState.activeSpace?.name ?? "Space",
      recording: recording,
      sessions: appState.captureRunLibrary.runs(forSpace: appState.activeSpaceId)
        .filter { $0.id != recorder.activeRunId }.map(Self.summary),
    )
  }

  func sessionTransactions(id: UUID) async throws(ControlFailure) -> [TransactionSnapshot] {
    guard let appState else { throw ControlFailure("Lens is not ready. Try again in a moment.") }
    let library = appState.captureRunLibrary
    guard library.runs(forSpace: appState.activeSpaceId).contains(where: { $0.id == id && $0.completedAt != nil }) else {
      throw ControlFailure(
        "No saved session with id \(id.uuidString) in the Space “\(appState.activeSpace?.name ?? "Space")”. "
          + "Call list_sessions; a recording in progress is read from the live capture."
      )
    }
    do {
      return try library.loadTransactions(runID: id).map(TransactionSnapshot.init(copying:))
    } catch {
      throw ControlFailure("Lens couldn't read the session: \(englishDescription(of: error))")
    }
  }

  func startRecording(_ metadata: SessionMetadata, client: ClientIdentity?) async throws(ControlFailure)
    -> SessionSummary {
    try await perform("Start recording “\(metadata.name ?? "untitled")”", client: client) { appState throws(ControlFailure) in
      guard appState.isProxyRunning else {
        throw ControlFailure("Lens's proxy isn't running, so nothing would be recorded. Call start_proxy first.")
      }
      guard !appState.captureRecorder.isRecording else {
        throw ControlFailure("Lens is already recording. Call stop_recording first.")
      }
      try Self.checkKeepsSessions(appState)
      appState.startRecording(Self.captureMetadata(metadata))
      guard let recording = await self.sessions().recording else {
        throw ControlFailure("Lens couldn't start the recording.")
      }
      return recording
    }
  }

  func stopRecording(client: ClientIdentity?) async throws(ControlFailure) -> SessionSummary {
    try await perform("Stop recording", client: client) { appState throws(ControlFailure) in
      try await self.finishRecording(in: appState)
    }
  }

  private static func checkKeepsSessions(_ appState: AppState) throws(ControlFailure) {
    if appState.isTeamSpace(appState.activeSpaceId) {
      throw ControlFailure("Team Spaces don't keep sessions. Ask the user to switch to a personal Space.")
    }
  }

  func saveSnapshot(
    _ metadata: SessionMetadata,
    transactionIDs: [UUID],
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> SessionSummary {
    try await perform(
      "Save \(transactionIDs.count) transactions as “\(metadata.name ?? "untitled")”",
      client: client,
    ) { appState throws(ControlFailure) in
      let wanted = Set(transactionIDs)
      var captured = [TrafficBodies]()
      for id in wanted {
        if let bodies = await appState.core.bodies(for: id) {
          captured.append(bodies)
        }
      }
      let transactions = captured
        .sorted { $0.row.sequenceNumber < $1.row.sequenceNumber }
        .map(HttpTransaction.init(copying:))
      guard !transactions.isEmpty else {
        throw ControlFailure("Those transactions are no longer in the live capture.")
      }
      try Self.checkKeepsSessions(appState)
      let saved: CaptureRunSummary?
      do {
        saved = try appState.captureRunLibrary.storeCapture(
          metadata: Self.captureMetadata(metadata),
          transactions: transactions,
          spaceId: appState.activeSpaceId,
          ruleSnapshot: appState.currentRuleSnapshot(),
        )
      } catch {
        throw ControlFailure("Lens couldn't save the session: \(englishDescription(of: error))")
      }
      guard let saved else {
        throw ControlFailure("Lens couldn't save the session: unknown error")
      }
      return Self.summary(saved)
    }
  }

  private func finishRecording(in appState: AppState) async throws(ControlFailure) -> SessionSummary {
    guard let id = await appState.captureRecorder.stop() else {
      throw ControlFailure("Lens isn't recording.")
    }
    guard let run = appState.captureRunLibrary.runs(forSpace: appState.activeSpaceId).first(where: { $0.id == id }) else {
      throw ControlFailure("The recording stopped, but Lens couldn't find the saved session.")
    }
    return Self.summary(run)
  }

  private static func summary(_ run: CaptureRunSummary) -> SessionSummary {
    SessionSummary(run)
  }

  private static func captureMetadata(_ metadata: SessionMetadata) -> CaptureMetadata {
    CaptureMetadata(metadata)
  }
}
