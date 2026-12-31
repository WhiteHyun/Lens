import ButtonsUI
import CodeEditorUI
import DesignTokens
import Foundation
import SwiftUI
import WorkspaceChromeUI

struct EditableBodyView: View {
  @Bindable var edit: BodyEditState
  let interceptionID: UUID

  @State private var isPlaced = false

  private struct Document: Hashable {
    let interceptionID: UUID
    let isShown: Bool
  }

  private var isShown: Bool {
    edit.held != nil && (isPlaced || edit.text.utf16.count <= HeldBody.shortLength)
  }

  var body: some View {
    let isShown = isShown
    BodyEditor(
      text: isShown ? $edit.text : .constant(""),
      format: $edit.format,
      formats: [.json, .text],
      height: nil,
      minHeight: 0,
      document: Document(interceptionID: interceptionID, isShown: isShown),
    )
    .disabled(!isShown)
    .overlay {
      if !isShown {
        LateSpinner().id(interceptionID)
      } else if let placeholder = edit.placeholder {
        Text(placeholder)
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 360)
          .allowsHitTesting(false)
      }
    }
    .padding(8)
    .background { WindowAccessor { _ in isPlaced = true } }
  }
}

private struct LateSpinner: View {
  @State private var isLate = false

  var body: some View {
    ProgressView()
      .controlSize(.small)
      .accessibilityLabel("Loading...")
      .opacity(isLate ? 1 : 0)
      .task { await wait() }
  }

  private func wait() async {
    try? await Task.sleep(for: WorkFeedback.patience)
    isLate = true
  }
}
