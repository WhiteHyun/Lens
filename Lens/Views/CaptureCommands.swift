import LensCoreKit
import ProxyEngine
import SwiftUI

struct CaptureCommands: Commands {
  let appState: AppState

  var body: some Commands {
    CommandMenu("Capture") {
      Button(appState.isProxyRunning ? "Stop Proxy" : "Start Proxy") {
        appState.proxyMenuItemSelected()
      }
      .disabled(appState.isStarting)

      Button(appState.isCapturePaused ? "Resume Capture" : "Pause Capture") {
        appState.pauseMenuItemSelected()
      }
      .keyboardShortcut("p", modifiers: [.command, .option])
      .disabled(!appState.isProxyRunning)

      Divider()

      Button(appState.captureRecorder.isRecording ? "Stop Recording" : "Start Recording…") {
        appState.recordMenuItemSelected()
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])
    }
  }
}
