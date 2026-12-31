import DeviceStatusClient
import Foundation
import SetupClient

public enum DeviceStatusCardState: Equatable, Sendable {
  case stopped
  case starting
  case paused
  case recording
  case healthy
  case warning(Warning)

  public enum Warning: Equatable, Sendable {
    case networkDisconnected
    case vpnDetected
    case helperNotInstalled
    case helperRequiresApproval
    case systemProxyRecoveryRequired
    case systemProxyDisabled
    case persistenceSafeMode
    case persistenceRelaunchRequired
    case certificateError
    case certificateRequired
    case mitmDisabled
    case simulatorCertMissing
    case simulatorCertError

    public var isError: Bool {
      switch self {
      case .networkDisconnected, .vpnDetected, .systemProxyRecoveryRequired, .certificateError: true
      default: false
      }
    }

    public var title: String {
      switch self {
      case .networkDisconnected: String(localized: "Network Offline")
      case .vpnDetected: String(localized: "VPN Detected")
      case .helperNotInstalled: String(localized: "Helper Required")
      case .helperRequiresApproval: String(localized: "Helper Approval Required")
      case .systemProxyRecoveryRequired: String(localized: "System Proxy Cleanup Required")
      case .systemProxyDisabled: String(localized: "System Proxy Off")
      case .persistenceSafeMode: String(localized: "Storage Safe Mode")
      case .persistenceRelaunchRequired: String(localized: "Storage Restored")
      case .certificateError: String(localized: "Certificate Error")
      case .certificateRequired: String(localized: "Certificate Required")
      case .mitmDisabled: String(localized: "HTTPS Inspection Off")
      case .simulatorCertMissing: String(localized: "Simulator Certificate")
      case .simulatorCertError: String(localized: "Simulator Certificate Error")
      }
    }

    public var message: String {
      switch self {
      case .networkDisconnected:
        String(localized: "Lens can't capture traffic while the network is offline.")
      case .vpnDetected:
        String(localized: "An active VPN connection may prevent Lens from capturing traffic correctly.")
      case .helperNotInstalled:
        String(localized: "The privileged helper is required to manage the system proxy.")
      case .helperRequiresApproval:
        String(localized: "Approve the Lens helper in Login Items to manage the system proxy.")
      case .systemProxyRecoveryRequired:
        String(localized: "Lens couldn't restore every network service. Retry cleanup before quitting.")
      case .systemProxyDisabled:
        String(localized: "System traffic isn't routed through Lens until the system proxy is enabled.")
      case .persistenceSafeMode:
        String(localized: "Changes and sessions are temporary and will be lost when Lens quits.")
      case .persistenceRelaunchRequired:
        String(localized: "Persistent storage is available again. Relaunch Lens to leave Safe Mode.")
      case .certificateError:
        String(localized: "Lens couldn't trust the certificate. Try installing it again.")
      case .certificateRequired:
        String(localized: "HTTPS traffic can't be inspected until the certificate is trusted.")
      case .mitmDisabled:
        String(localized: "HTTPS inspection is off. Enable MITM in Settings, then restart the proxy.")
      case .simulatorCertMissing:
        String(localized: "Install the Lens certificate on booted Simulators to inspect their HTTPS.")
      case .simulatorCertError:
        String(localized: "Lens couldn't install the certificate on a booted Simulator. Try again.")
      }
    }

    public var ctaTitle: String {
      switch self {
      case .networkDisconnected, .vpnDetected: String(localized: "Open Network Settings")
      case .helperNotInstalled: String(localized: "Install Helper")
      case .helperRequiresApproval: String(localized: "Open Login Items")
      case .systemProxyRecoveryRequired: String(localized: "Retry Cleanup")
      case .systemProxyDisabled: String(localized: "Enable System Proxy")
      case .persistenceSafeMode: String(localized: "Retry Storage")
      case .persistenceRelaunchRequired: String(localized: "Relaunch Lens")
      case .certificateError, .certificateRequired: String(localized: "Trust Certificate")
      case .mitmDisabled: String(localized: "Open Settings")
      case .simulatorCertMissing, .simulatorCertError: String(localized: "Install Simulator Certificate")
      }
    }

    public var isPersistenceWarning: Bool {
      switch self {
      case .persistenceSafeMode, .persistenceRelaunchRequired: true
      default: false
      }
    }
  }
}

extension DeviceStatusCardState {
  public enum HeaderAction: CaseIterable, Equatable, Sendable {
    case pauseCapture
    case resumeCapture
    case startProxy
    case stopRecording

    public var title: LocalizedStringResource {
      switch self {
      case .pauseCapture: "Pause Capture"
      case .resumeCapture: "Resume Capture"
      case .startProxy: "Start Proxy"
      case .stopRecording: "Stop Recording"
      }
    }

    public var symbol: String {
      switch self {
      case .pauseCapture: "pause.fill"
      case .resumeCapture, .startProxy: "play.fill"
      case .stopRecording: "stop.fill"
      }
    }

    public var shortcut: String? {
      switch self {
      case .pauseCapture, .resumeCapture: "⌥⌘P"
      case .startProxy: nil
      case .stopRecording: "⇧⌘R"
      }
    }
  }

  public var headerAction: HeaderAction? {
    switch self {
    case .healthy: .pauseCapture
    case .paused: .resumeCapture
    case .recording: .stopRecording
    case .stopped: .startProxy
    case .starting, .warning: nil
    }
  }
}

extension DeviceStatusCardState {
  public init(_ status: DeviceStatus) {
    self = Self.resolve(status)
  }

  private static func resolve(_ status: DeviceStatus) -> Self {
    if status.isStarting {
      return .starting
    }
    if status.requiresSystemProxyRecovery {
      return .warning(.systemProxyRecoveryRequired)
    }
    let storageWarning: Warning? =
      switch status.storage {
      case .persistent: nil
      case .safeMode: .persistenceSafeMode
      case .relaunchRequired: .persistenceRelaunchRequired
      }
    guard status.isProxyRunning else {
      return storageWarning.map(Self.warning) ?? .stopped
    }
    if status.isCapturePaused {
      return .paused
    }
    if !status.isNetworkAvailable {
      return .warning(.networkDisconnected)
    }
    if status.isVPNActive {
      return .warning(.vpnDetected)
    }
    if status.recording != nil {
      return .recording
    }
    if status.routesMacTraffic {
      switch status.helper {
      case .notInstalled: return .warning(.helperNotInstalled)
      case .requiresApproval: return .warning(.helperRequiresApproval)
      case .installed: break
      }
      if !status.isSystemProxyEnabled {
        return .warning(.systemProxyDisabled)
      }
    }
    switch status.certificate.status {
    case .error:
      return .warning(.certificateError)

    case .notInstalled, .mismatch:
      if status.routesMacTraffic {
        return .warning(.certificateRequired)
      }

    case .installed, .unknown:
      break
    }
    if !status.isHTTPSInspectionEnabled {
      return .warning(.mitmDisabled)
    }
    if status.isXcodeAvailable, case .error = status.simulatorCertificate {
      return .warning(.simulatorCertError)
    }
    if status.isXcodeAvailable, status.simulatorCertificate == .notInstalled {
      return .warning(.simulatorCertMissing)
    }
    return storageWarning.map(Self.warning) ?? .healthy
  }
}
