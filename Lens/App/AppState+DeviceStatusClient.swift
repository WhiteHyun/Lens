import AppFeature
import AppKit
import ComposableArchitecture
import DeviceStatusClient
import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import ServiceManagement
import SettingsFeature
import SettingsUI
import SetupClient

extension DeviceStatusClient {
  static func live(_ owner: WeakAppState) -> Self {
    DeviceStatusClient(
      statuses: {
        await observedValues { owner.appState?.deviceStatus ?? DeviceStatus() }
      },
      refreshHelper: { await owner.appState?.systemProxyManager.refreshHelperStatusDetectingManualLoad() },
      refreshCertificate: { owner.appState?.refreshCertificateStatus() },
      refreshSimulators: {
        guard let manager = owner.appState?.simulatorCertManager else { return }
        await manager.checkXcodeAvailability()
        if manager.isXcodeAvailable {
          await manager.refreshBootedDevices()
        }
      },
      prepareHelper: {
        guard let manager = owner.appState?.systemProxyManager else { return .notInstalled }
        try await manager.prepareHelper()
        return HelperState.Registration(manager.helperStatus)
      },
      enableSystemProxy: { _ = await owner.appState?.enableSystemProxy() },
      setRoutesMacTraffic: { routes in await owner.appState?.setRoutesMacTraffic(routes) },
      saveRoutesMacTraffic: { routes in
        guard let appState = owner.appState else { return }
        appState.routesMacTraffic = routes
        if !routes {
          appState.systemProxyManager.cancelEnableIntent()
        }
      },
      disableSystemProxy: { _ = await owner.appState?.disableSystemProxy() },
      trustCertificate: { owner.appState?.installCACertificate() },
      installSimulatorCertificate: { await owner.appState?.installSimulatorCertificate() },
      pauseCapture: { owner.appState?.core.setCapturePaused(true) },
      resumeCapture: { owner.appState?.core.setCapturePaused(false) },
      stopRecording: { await owner.appState?.stopRecording() },
      recoverStorage: { owner.appState?.persistenceHealth.performRecoveryAction() },
      openHTTPSSettings: {
        owner.appState?.appStore.send(.settings(.select(.https)))
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
      },
      openLoginItems: { SMAppService.openSystemSettingsLoginItems() },
    )
  }
}

extension AppState {
  fileprivate var deviceStatus: DeviceStatus {
    let recorder = captureRecorder
    let storage: DeviceStatus.Storage =
      switch persistenceHealth.mode {
      case .persistent: .persistent
      case .safeMode: .safeMode
      case .relaunchRequired: .relaunchRequired
      }
    return DeviceStatus(
      isStarting: isStarting,
      isProxyRunning: isProxyRunning,
      requiresSystemProxyRecovery: systemProxyManager.requiresRecovery,
      isCapturePaused: trafficMirror.isPaused,
      isNetworkAvailable: networkMonitor.isNetworkAvailable,
      isVPNActive: networkMonitor.isVPNActive,
      recording: recorder.isRecording
        ? DeviceStatus.Recording(
          startedAt: recorder.startedAt,
          requestCount: recorder.recordedRequestCount,
          byteCount: recorder.recordedByteCount,
        )
        : nil,
      helper: HelperState.Registration(systemProxyManager.helperStatus),
      isSystemProxyEnabled: systemProxyManager.isSystemProxyEnabled,
      routesMacTraffic: routesMacTraffic,
      certificate: CertificateTrust(certificateTrustManager),
      isHTTPSInspectionEnabled: proxyConfiguration.mitmEnabled,
      isXcodeAvailable: simulatorCertManager.isXcodeAvailable,
      simulatorCertificate: SimulatorTrust.Status(simulatorCertManager.installStatus),
      storage: storage,
      storageMessage: persistenceHealth.mode.message,
      endpointAddress: core.proxyListener.advertised?.displayAddress,
    )
  }
}
