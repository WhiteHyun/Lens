import DeviceStatusFeature
import Foundation

extension DeviceStatusCardState {
  static var snapshotOverride: Self? {
    #if DEBUG
    switch ProcessInfo.processInfo.environment["LENS_CARD_STATE"] {
    case "stopped": .stopped
    case "starting": .starting
    case "paused": .paused
    case "recording": .recording
    case "healthy": .healthy
    case "safemode": .warning(.persistenceSafeMode)
    case "storage-ready": .warning(.persistenceRelaunchRequired)
    case "network": .warning(.networkDisconnected)
    case "vpn": .warning(.vpnDetected)
    case "helper": .warning(.helperNotInstalled)
    case "approval": .warning(.helperRequiresApproval)
    case "recovery": .warning(.systemProxyRecoveryRequired)
    case "sysproxy": .warning(.systemProxyDisabled)
    case "certerror": .warning(.certificateError)
    case "cert": .warning(.certificateRequired)
    case "mitm": .warning(.mitmDisabled)
    case "simcert": .warning(.simulatorCertMissing)
    case "simcerterror": .warning(.simulatorCertError)
    default: nil
    }
    #else
    nil
    #endif
  }
}
