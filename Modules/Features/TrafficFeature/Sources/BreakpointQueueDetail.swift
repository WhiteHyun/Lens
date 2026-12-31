import BreakpointInterceptUI
import BreakpointQueueClient
import BreakpointQueueFeature
import ComposableArchitecture
import MotionUI
import ProxyEngine
import SwiftUI

struct BreakpointQueueDetail: View {
  let store: StoreOf<BreakpointQueueFeature>
  let interception: BreakpointInterception
  let editorStore: BreakpointQueueEditorStore

  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let listed = store.state.listed(breakpointEngine.activeInterceptions)
    BreakpointQueueDetailView(
      interception: interception,
      editorStore: editorStore,
      listedCount: listed.count,
      answer: { answered($0, showing: interception, listing: listed) },
    )
  }

  private func answered(
    _ answer: BreakpointQueueAnswer,
    showing shown: BreakpointInterception,
    listing listed: [BreakpointInterception],
  ) {
    let answers =
      switch answer {
      case .drop: [BreakpointAnswer(id: shown.id, kind: .drop)]
      case .resume: [resumed(shown)]
      case .resumeAll: listed.map(resumed)
      case .resumeOriginal: [BreakpointAnswer(id: shown.id, kind: .resumeUnchanged)]
      }
    let waiting = breakpointEngine.activeInterceptions
    store.send(
      .answered(answers, activeIds: waiting.map(\.id), visibleIds: store.state.listed(waiting).map(\.id)),
      animation: .lensToggle.unlessReduced(reduceMotion),
    )
  }

  private func resumed(_ interception: BreakpointInterception) -> BreakpointAnswer {
    BreakpointAnswer(
      id: interception.id,
      kind: editorStore.edited(interception).map(BreakpointAnswer.Kind.resume) ?? .resumeUnchanged,
    )
  }
}
