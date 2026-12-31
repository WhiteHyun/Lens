import AppFeature
import AppKit
import ComposableArchitecture
import MotionUI
import SessionsFeature
import SwiftUI
import ThemeUI
import UniformTypeIdentifiers

struct HARFileOpening: ViewModifier {
  let appState: AppState
  let drop: HARFileDrop

  func body(content: Content) -> some View {
    content
      .harImportPanel(store: appState.appStore.scope(state: \.sessions, action: \.sessions)) { file in
        appState.openHARFiles([file])
      }
      .onDrop(of: [.fileURL], delegate: HARFileDropDelegate(appState: appState, drop: drop))
  }
}

@Observable
final class HARFileDrop {
  var isOver = false

  // SwiftUI: names a drag's files only once they are dropped, so the pasteboard is read.
  static func files(on pasteboard: NSPasteboard) -> [URL] {
    let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    return (files as? [URL] ?? []).filter(\.isHARFile)
  }
}

private struct HARFileDropDelegate: DropDelegate {
  let appState: AppState
  let drop: HARFileDrop

  private var files: [URL] {
    HARFileDrop.files(on: NSPasteboard(name: .drag))
  }

  func validateDrop(info _: DropInfo) -> Bool {
    !appState.isMainWindowCovered && !files.isEmpty
  }

  func dropEntered(info _: DropInfo) {
    drop.isOver = true
  }

  func dropUpdated(info _: DropInfo) -> DropProposal? {
    DropProposal(operation: .copy)
  }

  func dropExited(info _: DropInfo) {
    drop.isOver = false
  }

  func performDrop(info _: DropInfo) -> Bool {
    drop.isOver = false
    let files = files
    appState.openHARFiles(files)
    return !files.isEmpty
  }
}

struct HARFileDropLine: View {
  let drop: HARFileDrop
  let shape: RoundedRectangle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.lensThemePalette) private var palette

  var body: some View {
    shape
      .strokeBorder(palette.fillAccent, lineWidth: 2)
      .opacity(drop.isOver ? 1 : 0)
      .animation(.lensHover.unlessReduced(reduceMotion), value: drop.isOver)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
