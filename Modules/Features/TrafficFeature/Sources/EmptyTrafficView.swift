import ButtonsUI
import DesignTokens
import ProxyControlClient
import SwiftUI

enum EmptyTraffic: Equatable {
  case proxyStopped(isStarting: Bool)
  case paused
  case thisMacNotRouted
  case waiting

  init(
    proxyStatus: ProxyStatus,
    isPaused: Bool,
    routesMacTraffic: Bool,
    isWholeCapture: Bool,
    hasSeenRequests: Bool,
  ) {
    self =
      if proxyStatus != .running {
        .proxyStopped(isStarting: proxyStatus == .starting)
      } else if isPaused {
        .paused
      } else if !routesMacTraffic, isWholeCapture, !hasSeenRequests {
        .thisMacNotRouted
      } else {
        .waiting
      }
  }
}

public struct EmptyTrafficActions {
  let routeMacTraffic: () -> Void
  let connectDevice: () -> Void

  public init(routeMacTraffic: @escaping () -> Void, connectDevice: @escaping () -> Void) {
    self.routeMacTraffic = routeMacTraffic
    self.connectDevice = connectDevice
  }
}

struct EmptyTrafficView: View {
  let reason: EmptyTraffic
  let onStartProxy: (() -> Void)?
  let onResumeCapture: () -> Void
  let actions: EmptyTrafficActions?

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "antenna.radiowaves.left.and.right")
    } description: {
      Text(explanation)
    } actions: {
      buttons
        .allowsWindowActivationEvents(false)
    }
    .accessibilityIdentifier("emptyTrafficState")
  }

  private var title: LocalizedStringKey {
    switch reason {
    case .proxyStopped: "No Traffic Captured"
    case .paused: "Capture Paused"
    case .thisMacNotRouted, .waiting: "Waiting for Requests"
    }
  }

  private var explanation: LocalizedStringKey {
    switch reason {
    case .proxyStopped: "Start the proxy and send requests to begin capturing traffic."
    case .paused: "New requests aren't being recorded."
    case .thisMacNotRouted: "This Mac's traffic doesn't go through Lens yet."
    case .waiting: "Requests appear here as they are sent."
    }
  }

  @ViewBuilder
  private var buttons: some View {
    switch reason {
    case .proxyStopped(isStarting: false):
      if let onStartProxy {
        Button("Start Proxy", action: onStartProxy)
          .buttonStyle(.lensPrimary)
      }

    case .paused:
      Button("Resume Capture", action: onResumeCapture)
        .buttonStyle(.lensPrimary)

    case .thisMacNotRouted:
      if let actions {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: AppLayout.Padding.sm) { routingButtons(actions) }
          VStack(spacing: AppLayout.Padding.sm) { routingButtons(actions) }
        }
      }

    case .proxyStopped(isStarting: true), .waiting:
      EmptyView()
    }
  }

  @ViewBuilder
  private func routingButtons(_ actions: EmptyTrafficActions) -> some View {
    Button("Route This Mac's Traffic", action: actions.routeMacTraffic)
      .buttonStyle(.lensPrimary)
    Button("Connect a Device…", action: actions.connectDevice)
      .buttonStyle(.lensQuiet)
  }
}
