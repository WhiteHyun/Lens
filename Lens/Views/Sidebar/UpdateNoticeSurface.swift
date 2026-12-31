import AlertUI
import AppKit
import SwiftUI

struct UpdateNoticeSurface: ViewModifier {
  var window: NSWindow?
  var showsSidebar: Bool
  @State private var reporter: UUID = .init()

  func body(content: Content) -> some View {
    let center = UpdateCenter.shared
    content
      .lensDialog(
        isPresented: .constant(center.showsWindowDialog),
        opensByItself: center.opensByItself,
        onEscape: center.cancel,
        onReturn: { Task { await center.returnPressed() } },
      ) {
        UpdateDialog(center: center)
      }
      .onChange(of: window, initial: true) { old, new in
        if let old, old !== new {
          UpdateCenter.shared.reportSidebar(isOpen: false, in: old, reporter: reporter, leaving: true)
        }
        report()
      }
      .onChange(of: showsSidebar) { report() }
      .onDisappear {
        guard let window else { return }
        UpdateCenter.shared.reportSidebar(isOpen: false, in: window, reporter: reporter, leaving: true)
      }
  }

  private func report() {
    guard let window else { return }
    UpdateCenter.shared.reportSidebar(isOpen: showsSidebar, in: window, reporter: reporter)
  }
}
