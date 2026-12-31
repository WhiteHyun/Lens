import LensCoreKit
import ProxyEngine
import SwiftUI

struct ProxyStartError: Identifiable {
  let id: UUID = .init()
  let message: String
  let isAboutPort: Bool

  // macOS: SMAppService.register() needs Developer ID signing, so a debug build can't install the helper.
  private static let releaseInstallHelperGuidance: String = .init(
    localized: "Open System Settings > General > Login Items and allow Lens. Then quit any duplicate Lens copies and try again."
  )
  private static let releaseHelperUnavailableGuidance: String = .init(
    localized: """
      The privileged helper is unavailable. Open System Settings > General > Login Items, allow Lens, \
      and try again. If Lens was moved or updated, quit duplicate copies and relaunch it from Applications.
      """
  )
  #if DEBUG
  private static let installHelperGuidance = """
    Debug builds cannot register the privileged helper. Load it manually by running ./load_helper.sh in Terminal, \
    then try again.
    """
  private static let helperUnavailableGuidance = """
    The privileged helper is unavailable. Run ./load_helper.sh in Terminal to load it, then try again. \
    If a Developer ID build of Lens registered the helper before, remove Lens from System Settings > General > \
    Login Items & Extensions first — that registration stops the debug helper from launching.
    """
  #else
  private static let installHelperGuidance = releaseInstallHelperGuidance
  private static let helperUnavailableGuidance = releaseHelperUnavailableGuidance
  #endif

  init(from error: any Error, port: Int) {
    let description = "\(error)"
    let isPortInUse = description.contains("address already in use") || description.contains("EADDRINUSE")
    let isPortRefused = description.contains("permission denied") || description.contains("EACCES")

    if let systemProxyFailure = error as? SystemProxyFailure {
      let guidance =
        switch systemProxyFailure.stage {
        case .installHelper:
          Self.installHelperGuidance

        case .connect, .helperHealthCheck, .helperCommunication:
          Self.helperUnavailableGuidance

        case .liveOwner:
          String(localized: "Quit the other running Lens copy, then try again.")

        default:
          String(
            localized: "Try again. If the problem continues, restart Lens before changing your system proxy manually."
          )
        }
      message = String(
        localized: "Could not enable the macOS system proxy:\n\(systemProxyFailure.localizedDescription)\n\n\(guidance)"
      )
      isAboutPort = false
      return
    }

    if let failure = error as? CoreFailure, failure.isExplained {
      message = failure.message
      isAboutPort = false
      return
    }

    if let coordinatorError = error as? ProxyCoordinatorError {
      message = coordinatorError.localizedDescription
      isAboutPort = false
      return
    }

    if let caLoadError = error as? CALoadError {
      let what = caLoadError.errorDescription ?? String(localized: "Stored CA failed integrity checks.")
      let how = caLoadError.recoverySuggestion ?? ""
      message = how.isEmpty ? what : "\(what)\n\n\(how)"
      isAboutPort = false
      return
    }

    isAboutPort = isPortInUse || isPortRefused
    if isPortInUse {
      message = String(
        localized: """
          Port \(String(port)) is already in use by another application.\n\n\
          Please change the port in Settings or quit the application using port \(String(port)).
          """
      )
    } else if isPortRefused {
      message = String(
        localized: """
          Permission denied to bind port \(String(port)).\n\n\
          Ports below 1024 require administrator privileges. Try a port number above 1024.
          """
      )
    } else {
      message = String(localized: "Could not start the proxy server:\n\(error.localizedDescription)")
    }
  }
}
