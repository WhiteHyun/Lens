import DesignTokens
import MotionUI
import SwiftUI

public struct RuleEditorLayout<Header: View, Content: View>: View {
  private let isInline: Bool
  private let spacing: CGFloat
  private let failedCount: Int
  private let blockedField: RuleEditorField?
  private let blockedCount: Int
  private let focusedField: FocusState<RuleEditorField?>.Binding
  @Binding private var isWhenExpanded: Bool
  private let header: Header
  private let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    isInline: Bool,
    spacing: CGFloat,
    failedCount: Int,
    blockedField: RuleEditorField?,
    blockedCount: Int,
    focusedField: FocusState<RuleEditorField?>.Binding,
    isWhenExpanded: Binding<Bool>,
    @ViewBuilder header: () -> Header,
    @ViewBuilder content: () -> Content,
  ) {
    self.isInline = isInline
    self.spacing = spacing
    self.failedCount = failedCount
    self.blockedField = blockedField
    self.blockedCount = blockedCount
    self.focusedField = focusedField
    _isWhenExpanded = isWhenExpanded
    self.header = header()
    self.content = content()
  }

  public var body: some View {
    if isInline {
      VStack(alignment: .leading, spacing: spacing) {
        header
        content
      }
      .onChange(of: blockedCount) { saveBlockedOnPage() }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        header
          .padding(.horizontal, AppLayout.Padding.xl)
          .padding(.bottom, AppLayout.Padding.sm)
        ScrollViewReader { scroller in
          scrollingContent
            .onChange(of: failedCount) { saveFailed(in: scroller) }
            .onChange(of: blockedCount) { Task { await saveBlocked(in: scroller) } }
        }
      }
    }
  }

  private var scrollingContent: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: spacing) {
        content
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, AppLayout.Padding.xl)
      .padding(.top, AppLayout.Padding.sm)
      .padding(.bottom, AppLayout.Padding.xl)
      .id(RuleEditorContentID())
    }
  }

  private func saveFailed(in scroller: ScrollViewProxy) {
    withAnimation(.lensSmooth.unlessReduced(reduceMotion)) {
      scroller.scrollTo(RuleEditorContentID(), anchor: .bottom)
    }
  }

  private func saveBlockedOnPage() {
    if let blockedField {
      focusedField.wrappedValue = blockedField
    }
  }

  private func saveBlocked(in scroller: ScrollViewProxy) async {
    guard let blockedField else { return }
    if blockedField.isInWhen, !isWhenExpanded {
      withAnimation(.lensToggle.unlessReduced(reduceMotion)) { isWhenExpanded = true }
      try? await Task.sleep(for: .milliseconds(50))
    }
    focusedField.wrappedValue = blockedField
    withAnimation(.lensSmooth.unlessReduced(reduceMotion)) {
      scroller.scrollTo(RuleEditorPart.field(blockedField))
    }
  }
}

private nonisolated struct RuleEditorContentID: Hashable {
}
