import AppFeature
import BreakpointQueueClient
import BreakpointQueueFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import SwiftUI
import TrafficFeature

extension AppState {
  func showBreakpointQueue(animation: Animation? = nil) {
    let waiting = breakpointMirror.activeInterceptions.sorted { $0.createdAt < $1.createdAt }
    guard let oldest = waiting.first else { return }
    showBreakpointQueue(
      at: oldest.id,
      orderedIds: waiting.map(\.id),
      animation: selectedSidebarSection == .allTraffic ? animation : nil,
    )
  }

  func closeBreakpointQueue(animation: Animation? = nil) {
    appStore.send(.traffic(.queue(.dismissed)), animation: animation)
  }

  func answerBreakpoints(_ answers: [BreakpointAnswer]) {
    guard !answers.isEmpty else { return }
    AppTelemetry.record(.breakpointResolved)
    for answer in answers {
      switch answer.kind {
      case .drop: core.dropInterception(answer.id)
      case let .resume(edited): core.resumeInterception(answer.id, with: edited)
      case .resumeUnchanged: core.resumeInterceptionUnchanged(answer.id)
      }
    }
    breakpointMirror.mirrorAnswered(Set(answers.map(\.id)))
  }
}
