import AppKit
import DesignTokens
import LensFoundation
import SwiftUI
import UniformTypeIdentifiers

struct RuleDropModifier: ViewModifier {
  let row: RuleTree.Item?
  let isEnabled: Bool
  @Binding var target: RulesPageModel.DropTarget?
  let resolve: (_ location: CGPoint, _ size: CGSize) -> RulesPageModel.DropTarget?
  let perform: @MainActor @Sendable (RulesPageModel.DropTarget, String) -> Void
  let didDrop: () -> Void

  @State private var size: CGSize = .zero

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
      .onDrop(
        of: [.text],
        delegate: Delegate(
          row: row,
          isEnabled: isEnabled,
          size: size,
          target: $target,
          resolve: resolve,
          perform: perform,
          didDrop: didDrop,
        ),
      )
  }

  private struct Delegate: DropDelegate {
    let row: RuleTree.Item?
    let isEnabled: Bool
    let size: CGSize
    @Binding var target: RulesPageModel.DropTarget?
    let resolve: (CGPoint, CGSize) -> RulesPageModel.DropTarget?
    let perform: @MainActor @Sendable (RulesPageModel.DropTarget, String) -> Void
    let didDrop: () -> Void

    func validateDrop(info: DropInfo) -> Bool {
      isEnabled && info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
      target = resolve(info.location, size)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
      let resolved = resolve(info.location, size)
      if resolved != target {
        target = resolved
      }
      return DropProposal(operation: resolved == nil ? .forbidden : .move)
    }

    func dropExited(info _: DropInfo) {
      if target?.row == row {
        target = nil
      }
    }

    func performDrop(info: DropInfo) -> Bool {
      target = nil
      defer { didDrop() }
      guard let resolved = resolve(info.location, size), let provider = info.itemProviders(for: [.text]).first else {
        return false
      }
      let perform = perform
      _ = provider.loadObject(ofClass: NSString.self) { object, _ in
        guard let token = object as? String else { return }
        Task { @MainActor in perform(resolved, token) }
      }
      return true
    }
  }
}

struct RuleInsertionLine: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let ink = LensInk.color(0.85, scheme: colorScheme)
    HStack(spacing: 0) {
      Circle()
        .strokeBorder(ink, lineWidth: 2)
        .frame(width: 8, height: 8)
      Rectangle()
        .fill(ink)
        .frame(height: 2)
    }
    .frame(height: 8)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

enum RuleDragToken {
  static func token(_ items: [RuleTree.Item]) -> String {
    items.map { item in
      switch item {
      case let .folder(id): "lens-rule-folder:\(id.uuidString)"
      case let .rule(id): "lens-rule:\(id.uuidString)"
      }
    }
    .joined(separator: "\n")
  }

  static func items(_ token: String) -> [RuleTree.Item] {
    token.split(separator: "\n").compactMap { line in
      guard let id = line.split(separator: ":").last.flatMap({ UUID(uuidString: String($0)) }) else { return nil }
      if line.hasPrefix("lens-rule-folder:") {
        return .folder(id)
      }
      return line.hasPrefix("lens-rule:") ? .rule(id) : nil
    }
  }
}
